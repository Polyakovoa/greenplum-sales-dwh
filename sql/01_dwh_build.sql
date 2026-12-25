-- Итоговый проект Greenplum: DWH для анализа продаж и маркетинга
-- Исполнитель: студент группы М25-555 Поляков Олег Андреевич
-- Файл 1: Создание схем, таблиц, загрузка STG и DDS, ANALYZE

-- 1. Создание схем

CREATE SCHEMA IF NOT EXISTS stg;
CREATE SCHEMA IF NOT EXISTS dds;
CREATE SCHEMA IF NOT EXISTS cdm;

-- 2. Слой STG (сырые данные)

CREATE TABLE IF NOT EXISTS stg.customers (
    customer_id      INT            NOT NULL,
    customer_name    TEXT           NOT NULL,
    signup_dt        DATE           NOT NULL,
    region           TEXT           NOT NULL,
    customer_segment TEXT           NOT NULL
) DISTRIBUTED BY (customer_id);

CREATE TABLE IF NOT EXISTS stg.channels (
    channel_id   INT  NOT NULL,
    channel_name TEXT NOT NULL,
    channel_type TEXT NOT NULL
) DISTRIBUTED REPLICATED;

CREATE TABLE IF NOT EXISTS stg.campaigns (
    campaign_id   INT            NOT NULL,
    campaign_name TEXT           NOT NULL,
    channel_id    INT            NOT NULL,
    start_dt      DATE           NOT NULL,
    end_dt        DATE           NOT NULL,
    budget        NUMERIC(12, 2) NOT NULL
) DISTRIBUTED REPLICATED;

CREATE TABLE IF NOT EXISTS stg.orders (
    order_id     INT            NOT NULL,
    order_dt     DATE           NOT NULL,
    customer_id  INT            NOT NULL,
    campaign_id  INT            NOT NULL,
    order_amount NUMERIC(12, 2) NOT NULL,
    order_status TEXT           NOT NULL
)
DISTRIBUTED BY (order_id)
PARTITION BY RANGE (order_dt) (
    START (DATE '2026-01-01')
    END (DATE '2027-01-01')
    EVERY (INTERVAL '1 month'),
    DEFAULT PARTITION other_dates
);

CREATE TABLE IF NOT EXISTS stg.order_items (
    order_item_id INT            NOT NULL,
    order_id      INT            NOT NULL,
    product_id    INT            NOT NULL,
    product_name  TEXT           NOT NULL,
    quantity      INT            NOT NULL,
    price         NUMERIC(12, 2) NOT NULL
) DISTRIBUTED BY (order_id);

-- 3. Генерация и загрузка тестовых данных в STG

INSERT INTO stg.channels (channel_id, channel_name, channel_type) VALUES
    (1, 'Яндекс.Директ', 'Paid Search'),
    (2, 'VK Реклама', 'Social Media'),
    (3, 'Telegram Ads', 'Messenger'),
    (4, 'Email-рассылка', 'Direct');

INSERT INTO stg.campaigns (campaign_id, campaign_name, channel_id, start_dt, end_dt, budget)
SELECT
    g AS campaign_id,
    'Campaign ' || g AS campaign_name,
    ((g - 1) % 4) + 1 AS channel_id,
    DATE '2026-01-01' + ((g - 1) * 15) AS start_dt,
    DATE '2026-01-01' + ((g - 1) * 15) + 60 AS end_dt,
    ROUND((50000 + random() * 150000)::NUMERIC, 2) AS budget
FROM generate_series(1, 10) AS g;

INSERT INTO stg.customers (customer_id, customer_name, signup_dt, region, customer_segment)
SELECT
    g AS customer_id,
    'Customer ' || g AS customer_name,
    DATE '2025-10-01' + (random() * 180)::INT AS signup_dt,
    CASE (random() * 3)::INT
        WHEN 0 THEN 'Москва'
        WHEN 1 THEN 'Санкт-Петербург'
        WHEN 2 THEN 'Самара'
        ELSE 'Казань'
    END AS region,
    CASE
        WHEN random() < 0.2 THEN 'VIP'
        WHEN random() < 0.6 THEN 'Standard'
        ELSE 'New'
    END AS customer_segment
FROM generate_series(1, 100) AS g;

INSERT INTO stg.orders (order_id, order_dt, customer_id, campaign_id, order_amount, order_status)
SELECT
    g AS order_id,
    DATE '2026-01-01' + (random() * 364)::INT AS order_dt,
    1 + (random() * 99)::INT AS customer_id,
    1 + (random() * 9)::INT AS campaign_id,
    ROUND((500 + random() * 19500)::NUMERIC, 2) AS order_amount,
    CASE
        WHEN r < 0.75 THEN 'completed'
        WHEN r < 0.90 THEN 'cancelled'
        ELSE 'returned'
    END AS order_status
FROM (
    SELECT g, random() AS r
    FROM generate_series(1, 600) AS g
) AS s;

INSERT INTO stg.order_items (order_item_id, order_id, product_id, product_name, quantity, price)
SELECT
    g AS order_item_id,
    1 + (random() * 599)::INT AS order_id,
    1 + (random() * 49)::INT AS product_id,
    'Product ' || (1 + (random() * 49)::INT) AS product_name,
    1 + (random() * 4)::INT AS quantity,
    ROUND((100 + random() * 4900)::NUMERIC, 2) AS price
FROM generate_series(1, 2000) AS g;

-- 4. Слой DDS (измерения и факты)

CREATE TABLE IF NOT EXISTS dds.dim_customers (
    customer_id      INT       NOT NULL,
    customer_name    TEXT      NOT NULL,
    signup_dt        DATE      NOT NULL,
    region           TEXT      NOT NULL,
    customer_segment TEXT      NOT NULL,
    load_dt          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    load_src         TEXT      NOT NULL
) DISTRIBUTED BY (customer_id);

CREATE TABLE IF NOT EXISTS dds.dim_channels (
    channel_id   INT       NOT NULL,
    channel_name TEXT      NOT NULL,
    channel_type TEXT      NOT NULL,
    load_dt      TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    load_src     TEXT      NOT NULL
) DISTRIBUTED REPLICATED;

CREATE TABLE IF NOT EXISTS dds.dim_campaigns (
    campaign_id   INT            NOT NULL,
    campaign_name TEXT           NOT NULL,
    channel_id    INT            NOT NULL,
    start_dt      DATE           NOT NULL,
    end_dt        DATE           NOT NULL,
    budget        NUMERIC(12, 2) NOT NULL,
    load_dt       TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    load_src      TEXT           NOT NULL
) DISTRIBUTED REPLICATED;

CREATE TABLE IF NOT EXISTS dds.fact_orders (
    order_id     INT            NOT NULL,
    order_dt     DATE           NOT NULL,
    customer_id  INT            NOT NULL,
    campaign_id  INT            NOT NULL,
    order_amount NUMERIC(12, 2) NOT NULL,
    order_status TEXT           NOT NULL,
    load_dt      TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    load_src     TEXT           NOT NULL
)
WITH (appendoptimized = true, compresstype = zstd, compresslevel = 2)
DISTRIBUTED BY (order_id)
PARTITION BY RANGE (order_dt) (
    START (DATE '2026-01-01')
    END (DATE '2027-01-01')
    EVERY (INTERVAL '1 month'),
    DEFAULT PARTITION other_dates
);

CREATE TABLE IF NOT EXISTS dds.fact_order_items (
    order_item_id INT            NOT NULL,
    order_id      INT            NOT NULL,
    product_id    INT            NOT NULL,
    product_name  TEXT           NOT NULL,
    quantity      INT            NOT NULL,
    price         NUMERIC(12, 2) NOT NULL,
    load_dt       TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    load_src      TEXT           NOT NULL
)
WITH (appendoptimized = true, compresstype = zstd, compresslevel = 2)
DISTRIBUTED BY (order_id);

-- Загрузка измерений из STG
INSERT INTO dds.dim_customers (customer_id, customer_name, signup_dt, region, customer_segment, load_dt, load_src)
SELECT DISTINCT
    customer_id, customer_name, signup_dt, region, customer_segment,
    CURRENT_TIMESTAMP, 'stg.customers'
FROM stg.customers;

INSERT INTO dds.dim_channels (channel_id, channel_name, channel_type, load_dt, load_src)
SELECT DISTINCT
    channel_id, channel_name, channel_type,
    CURRENT_TIMESTAMP, 'stg.channels'
FROM stg.channels;

INSERT INTO dds.dim_campaigns (campaign_id, campaign_name, channel_id, start_dt, end_dt, budget, load_dt, load_src)
SELECT DISTINCT
    campaign_id, campaign_name, channel_id, start_dt, end_dt, budget,
    CURRENT_TIMESTAMP, 'stg.campaigns'
FROM stg.campaigns;

-- Загрузка фактов из STG
INSERT INTO dds.fact_orders (order_id, order_dt, customer_id, campaign_id, order_amount, order_status, load_dt, load_src)
SELECT
    order_id, order_dt, customer_id, campaign_id, order_amount, order_status,
    CURRENT_TIMESTAMP, 'stg.orders'
FROM stg.orders;

INSERT INTO dds.fact_order_items (order_item_id, order_id, product_id, product_name, quantity, price, load_dt, load_src)
SELECT
    order_item_id, order_id, product_id, product_name, quantity, price,
    CURRENT_TIMESTAMP, 'stg.order_items'
FROM stg.order_items;

-- 5. Сбор статистики по слою DDS

ANALYZE dds.dim_customers;
ANALYZE dds.dim_channels;
ANALYZE dds.dim_campaigns;
ANALYZE dds.fact_orders;
ANALYZE dds.fact_order_items;