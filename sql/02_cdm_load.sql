-- Итоговый проект Greenplum: DWH для анализа продаж и маркетинга
-- Исполнитель: студент группы М25-555 Поляков Олег Андреевич
-- Файл 2: Создание и наполнение витрины cdm.dm_sales_performance

-- Ключ дистрибуции (report_dt, campaign_id) выбран для
-- устранения перекоса данных между сегментами.
CREATE TABLE IF NOT EXISTS cdm.dm_sales_performance (
    report_dt        DATE           NOT NULL,
    campaign_id      INT            NOT NULL,
    campaign_name    TEXT           NOT NULL,
    channel_id       INT            NOT NULL,
    channel_name     TEXT           NOT NULL,
    orders_count     BIGINT         NOT NULL,
    customers_count  BIGINT         NOT NULL,
    order_amount     NUMERIC(14, 2) NOT NULL,
    avg_order_amount NUMERIC(14, 2) NOT NULL,
    new_customers    BIGINT         NOT NULL,
    campaign_budget  NUMERIC(14, 2) NOT NULL,
    spend            NUMERIC(14, 2) NOT NULL,
    revenue          NUMERIC(14, 2) NOT NULL,
    roi              NUMERIC(10, 2) NOT NULL
)
WITH (appendoptimized = true, compresstype = zstd, compresslevel = 2)
DISTRIBUTED BY (report_dt, campaign_id);

-- Перезагрузка витрины (идемпотентно при повторном запуске)
TRUNCATE TABLE cdm.dm_sales_performance;

INSERT INTO cdm.dm_sales_performance (
    report_dt,
    campaign_id,
    campaign_name,
    channel_id,
    channel_name,
    orders_count,
    customers_count,
    order_amount,
    avg_order_amount,
    new_customers,
    campaign_budget,
    spend,
    revenue,
    roi
)
WITH customer_first_order AS (
    SELECT
        customer_id,
        MIN(order_dt) AS first_order_dt
    FROM dds.fact_orders
    WHERE order_status = 'completed'
    GROUP BY customer_id
),
daily_agg AS (
    SELECT
        fo.order_dt AS report_dt,
        c.campaign_id,
        c.campaign_name,
        ch.channel_id,
        ch.channel_name,
        COUNT(DISTINCT fo.order_id) AS orders_count,
        COUNT(DISTINCT fo.customer_id) AS customers_count,
        SUM(fo.order_amount) AS order_amount,
        COUNT(DISTINCT CASE WHEN fo.order_dt = cfo.first_order_dt THEN fo.customer_id END) AS new_customers,
        c.budget AS campaign_budget,
        ROUND(c.budget / NULLIF((c.end_dt - c.start_dt + 1), 0), 2) AS spend
    FROM dds.fact_orders fo
    JOIN dds.dim_campaigns c ON fo.campaign_id = c.campaign_id
    JOIN dds.dim_channels ch ON c.channel_id = ch.channel_id
    JOIN customer_first_order cfo ON fo.customer_id = cfo.customer_id
    WHERE fo.order_status = 'completed'
    GROUP BY
        fo.order_dt,
        c.campaign_id,
        c.campaign_name,
        ch.channel_id,
        ch.channel_name,
        c.budget,
        c.start_dt,
        c.end_dt
)
SELECT
    report_dt,
    campaign_id,
    campaign_name,
    channel_id,
    channel_name,
    orders_count,
    customers_count,
    order_amount,
    ROUND(order_amount / NULLIF(orders_count, 0), 2) AS avg_order_amount,
    new_customers,
    campaign_budget,
    spend,
    order_amount AS revenue,
    ROUND((order_amount - spend) / NULLIF(spend, 0) * 100, 2) AS roi
FROM daily_agg;

-- Сбор статистики по витрине
ANALYZE cdm.dm_sales_performance;