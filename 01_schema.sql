-- Online Bookstore Analytics | SQLite
-- Schema: 5 tables with primary/foreign keys

PRAGMA foreign_keys = ON;

DROP TABLE IF EXISTS order_items;
DROP TABLE IF EXISTS orders;
DROP TABLE IF EXISTS marketing_spend;
DROP TABLE IF EXISTS customers;
DROP TABLE IF EXISTS books;

CREATE TABLE books (
    book_id   INTEGER PRIMARY KEY,
    title     TEXT    NOT NULL,
    author    TEXT    NOT NULL,
    genre     TEXT    NOT NULL,
    price     REAL    NOT NULL CHECK (price > 0),
    cost      REAL    NOT NULL CHECK (cost > 0),
    stock     INTEGER NOT NULL CHECK (stock >= 0)
);

CREATE TABLE customers (
    customer_id         INTEGER PRIMARY KEY,
    name                TEXT NOT NULL,
    city                TEXT NOT NULL,
    signup_date         DATE NOT NULL,
    acquisition_channel TEXT NOT NULL      -- Instagram, Google Ads, Referral, Email, Organic
);

CREATE TABLE orders (
    order_id    INTEGER PRIMARY KEY,
    customer_id INTEGER NOT NULL REFERENCES customers(customer_id),
    order_date  DATE    NOT NULL
);

CREATE TABLE order_items (
    order_item_id INTEGER PRIMARY KEY,
    order_id      INTEGER NOT NULL REFERENCES orders(order_id),
    book_id       INTEGER NOT NULL REFERENCES books(book_id),
    quantity      INTEGER NOT NULL CHECK (quantity > 0),
    unit_price    REAL    NOT NULL
);

CREATE TABLE marketing_spend (
    spend_id INTEGER PRIMARY KEY,
    channel  TEXT NOT NULL,
    month    TEXT NOT NULL,                -- 'YYYY-MM'
    spend    REAL NOT NULL
);

CREATE INDEX idx_orders_customer ON orders(customer_id);
CREATE INDEX idx_items_order     ON order_items(order_id);
CREATE INDEX idx_items_book      ON order_items(book_id);
