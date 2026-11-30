-- Online Bookstore Analytics | SQLite 3.25+ (window functions)
-- "As-of" date for recency/churn logic: 2025-12-31

-- Q1. Revenue, profit and rank of each book within its genre  [JOIN, GROUP BY, RANK() window]
WITH book_sales AS (
    SELECT b.book_id, b.title, b.genre,
           SUM(oi.quantity)                              AS units_sold,
           ROUND(SUM(oi.quantity * oi.unit_price), 2)    AS revenue,
           ROUND(SUM(oi.quantity * (oi.unit_price - b.cost)), 2) AS profit
    FROM order_items oi
    JOIN books b ON b.book_id = oi.book_id
    GROUP BY b.book_id, b.title, b.genre
)
SELECT genre, title, units_sold, revenue, profit,
       RANK() OVER (PARTITION BY genre ORDER BY revenue DESC) AS rank_in_genre
FROM book_sales
ORDER BY genre, rank_in_genre;

-- Q2. Genre contribution to total revenue  [CTE, window SUM() OVER ()]
WITH genre_rev AS (
    SELECT b.genre, SUM(oi.quantity * oi.unit_price) AS revenue
    FROM order_items oi JOIN books b ON b.book_id = oi.book_id
    GROUP BY b.genre
)
SELECT genre, ROUND(revenue, 2) AS revenue,
       ROUND(100.0 * revenue / SUM(revenue) OVER (), 1) AS pct_of_total
FROM genre_rev
ORDER BY revenue DESC;

-- Q3. Monthly revenue, running total and month-over-month growth  [CTE, SUM() OVER, LAG()]
WITH monthly AS (
    SELECT strftime('%Y-%m', o.order_date) AS month,
           SUM(oi.quantity * oi.unit_price) AS revenue
    FROM orders o JOIN order_items oi ON oi.order_id = o.order_id
    GROUP BY month
)
SELECT month,
       ROUND(revenue, 2) AS revenue,
       ROUND(SUM(revenue) OVER (ORDER BY month), 2) AS running_total,
       ROUND(100.0 * (revenue - LAG(revenue) OVER (ORDER BY month))
             / LAG(revenue) OVER (ORDER BY month), 1) AS mom_growth_pct
FROM monthly
ORDER BY month;

-- Q4. Low-stock alert: books with stock < 15 and their units sold in the last 90 days
SELECT b.book_id, b.title, b.stock,
       COALESCE(SUM(CASE WHEN o.order_date >= date('2025-12-31','-90 day') THEN oi.quantity END), 0) AS units_sold_90d
FROM books b
LEFT JOIN order_items oi ON oi.book_id = b.book_id
LEFT JOIN orders o       ON o.order_id = oi.order_id
WHERE b.stock < 15
GROUP BY b.book_id, b.title, b.stock
ORDER BY units_sold_90d DESC;

-- Q5. Average order value (AOV) and repeat-purchase rate  [CTE]
WITH order_totals AS (
    SELECT o.order_id, o.customer_id, SUM(oi.quantity * oi.unit_price) AS order_value
    FROM orders o JOIN order_items oi ON oi.order_id = o.order_id
    GROUP BY o.order_id, o.customer_id
),
cust_orders AS (
    SELECT customer_id, COUNT(*) AS n_orders FROM order_totals GROUP BY customer_id
)
SELECT ROUND((SELECT AVG(order_value) FROM order_totals), 2)                          AS aov,
       COUNT(*)                                                                      AS buying_customers,
       SUM(CASE WHEN n_orders > 1 THEN 1 ELSE 0 END)                                 AS repeat_customers,
       ROUND(100.0 * SUM(CASE WHEN n_orders > 1 THEN 1 ELSE 0 END) / COUNT(*), 1)    AS repeat_rate_pct
FROM cust_orders;

-- Q6. RFM segmentation  [CTEs, julianday(), NTILE() window]
WITH customer_metrics AS (
    SELECT c.customer_id, c.name, c.acquisition_channel,
           CAST(julianday('2025-12-31') - julianday(MAX(o.order_date)) AS INTEGER) AS recency_days,
           COUNT(DISTINCT o.order_id)                  AS frequency,
           ROUND(SUM(oi.quantity * oi.unit_price), 2)  AS monetary
    FROM customers c
    JOIN orders o       ON o.customer_id = c.customer_id
    JOIN order_items oi ON oi.order_id = o.order_id
    GROUP BY c.customer_id, c.name, c.acquisition_channel
),
rfm_scores AS (
    SELECT *,
           NTILE(4) OVER (ORDER BY recency_days DESC) AS r_score,   -- 4 = most recent
           NTILE(4) OVER (ORDER BY frequency)         AS f_score,
           NTILE(4) OVER (ORDER BY monetary)          AS m_score
    FROM customer_metrics
)
SELECT customer_id, name, recency_days, frequency, monetary, r_score, f_score, m_score,
       CASE WHEN r_score >= 3 AND f_score >= 3 AND m_score >= 3 THEN 'Champions'
            WHEN r_score >= 3 AND f_score >= 2                  THEN 'Loyal / Active'
            WHEN r_score <= 2 AND f_score >= 3                  THEN 'At Risk'
            WHEN r_score <= 2                                   THEN 'Lapsing'
            ELSE 'New / Low value' END AS segment
FROM rfm_scores
ORDER BY monetary DESC;

-- Q6b. Segment summary
WITH customer_metrics AS (
    SELECT c.customer_id,
           CAST(julianday('2025-12-31') - julianday(MAX(o.order_date)) AS INTEGER) AS recency_days,
           COUNT(DISTINCT o.order_id) AS frequency,
           SUM(oi.quantity * oi.unit_price) AS monetary
    FROM customers c JOIN orders o ON o.customer_id = c.customer_id
    JOIN order_items oi ON oi.order_id = o.order_id
    GROUP BY c.customer_id
),
rfm_scores AS (
    SELECT *, NTILE(4) OVER (ORDER BY recency_days DESC) AS r_score,
              NTILE(4) OVER (ORDER BY frequency) AS f_score,
              NTILE(4) OVER (ORDER BY monetary) AS m_score
    FROM customer_metrics
),
segmented AS (
    SELECT *, CASE WHEN r_score >= 3 AND f_score >= 3 AND m_score >= 3 THEN 'Champions'
                   WHEN r_score >= 3 AND f_score >= 2 THEN 'Loyal / Active'
                   WHEN r_score <= 2 AND f_score >= 3 THEN 'At Risk'
                   WHEN r_score <= 2 THEN 'Lapsing'
                   ELSE 'New / Low value' END AS segment
    FROM rfm_scores
)
SELECT segment, COUNT(*) AS customers, ROUND(SUM(monetary), 2) AS revenue,
       ROUND(100.0 * SUM(monetary) / SUM(SUM(monetary)) OVER (), 1) AS pct_revenue
FROM segmented GROUP BY segment ORDER BY revenue DESC;

-- Q7. Churn: no purchase in the last 180 days, by acquisition channel  [CTE, LEFT JOIN]
WITH last_purchase AS (
    SELECT c.customer_id, c.acquisition_channel, MAX(o.order_date) AS last_order
    FROM customers c LEFT JOIN orders o ON o.customer_id = c.customer_id
    GROUP BY c.customer_id, c.acquisition_channel
)
SELECT acquisition_channel,
       COUNT(*) AS customers,
       SUM(CASE WHEN last_order IS NULL OR last_order < date('2025-12-31','-180 day') THEN 1 ELSE 0 END) AS churned,
       ROUND(100.0 * SUM(CASE WHEN last_order IS NULL OR last_order < date('2025-12-31','-180 day') THEN 1 ELSE 0 END) / COUNT(*), 1) AS churn_rate_pct
FROM last_purchase
GROUP BY acquisition_channel
ORDER BY churn_rate_pct DESC;

-- Q8. Frequently co-purchased book pairs  [self-join on order_items]
SELECT b1.title AS book_a, b2.title AS book_b,
       b1.genre AS genre_a, b2.genre AS genre_b,
       COUNT(*) AS times_bought_together
FROM order_items a
JOIN order_items b ON a.order_id = b.order_id AND a.book_id < b.book_id
JOIN books b1 ON b1.book_id = a.book_id
JOIN books b2 ON b2.book_id = b.book_id
GROUP BY a.book_id, b.book_id
HAVING COUNT(*) >= 3
ORDER BY times_bought_together DESC
LIMIT 10;

-- Q9. Marketing efficiency by channel: CAC, revenue per customer, ROI  [CTEs, JOIN]
WITH spend AS (
    SELECT channel, SUM(spend) AS total_spend FROM marketing_spend GROUP BY channel
),
cust_rev AS (
    SELECT c.acquisition_channel AS channel,
           COUNT(DISTINCT c.customer_id) AS customers,
           COALESCE(SUM(oi.quantity * oi.unit_price), 0) AS revenue
    FROM customers c
    LEFT JOIN orders o       ON o.customer_id = c.customer_id
    LEFT JOIN order_items oi ON oi.order_id = o.order_id
    GROUP BY c.acquisition_channel
)
SELECT s.channel, cr.customers,
       ROUND(s.total_spend, 0) AS spend,
       ROUND(cr.revenue, 0)    AS revenue,
       ROUND(s.total_spend / cr.customers, 0) AS cac,
       ROUND(cr.revenue / cr.customers, 0)    AS revenue_per_customer,
       ROUND((cr.revenue - s.total_spend) / s.total_spend, 2) AS roi
FROM spend s JOIN cust_rev cr ON cr.channel = s.channel
ORDER BY roi DESC;

-- Q10. Top 3 customers in each city by spend  [ROW_NUMBER() window]
WITH city_spend AS (
    SELECT c.city, c.name, SUM(oi.quantity * oi.unit_price) AS spend
    FROM customers c JOIN orders o ON o.customer_id = c.customer_id
    JOIN order_items oi ON oi.order_id = o.order_id
    GROUP BY c.city, c.customer_id, c.name
),
ranked AS (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY city ORDER BY spend DESC) AS rn FROM city_spend
)
SELECT city, name, ROUND(spend, 0) AS spend, rn FROM ranked WHERE rn <= 3 ORDER BY city, rn;
