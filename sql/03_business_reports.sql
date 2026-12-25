-- Итоговый проект Greenplum: DWH для анализа продаж и маркетинга
-- Исполнитель: студент группы М25-555 Поляков Олег Андреевич
-- Файл 3: Бизнес-отчёты на базе cdm.dm_sales_performance

-- Отчёт 1: Топ кампаний по ROI
SELECT
    campaign_id,
    campaign_name,
    channel_name,
    SUM(orders_count) AS total_orders,
    SUM(revenue) AS total_revenue,
    SUM(spend) AS total_spend,
    ROUND((SUM(revenue) - SUM(spend)) / NULLIF(SUM(spend), 0) * 100, 2) AS total_roi_pct
FROM cdm.dm_sales_performance
GROUP BY campaign_id, campaign_name, channel_name
ORDER BY total_roi_pct DESC;

-- Отчёт 2: Сравнение фактических затрат и бюджета
SELECT
    campaign_id,
    campaign_name,
    MAX(campaign_budget) AS campaign_budget,
    SUM(spend) AS total_spend,
    MAX(campaign_budget) - SUM(spend) AS budget_remaining,
    ROUND(SUM(spend) / NULLIF(MAX(campaign_budget), 0) * 100, 2) AS budget_utilization_pct
FROM cdm.dm_sales_performance
GROUP BY campaign_id, campaign_name
ORDER BY budget_utilization_pct DESC;

-- Отчёт 3: Анализ новых клиентов в кампании
SELECT
    campaign_id,
    campaign_name,
    channel_name,
    SUM(customers_count) AS total_customers,
    SUM(new_customers) AS total_new_customers,
    ROUND(SUM(new_customers)::NUMERIC / NULLIF(SUM(customers_count), 0) * 100, 2) AS new_customers_share_pct,
    ROUND(SUM(spend) / NULLIF(SUM(new_customers), 0), 2) AS cac_cost_per_new_customer
FROM cdm.dm_sales_performance
GROUP BY campaign_id, campaign_name, channel_name
ORDER BY total_new_customers DESC;

-- Отчёт 4: Отчёт по рекламным каналам
SELECT
    channel_id,
    channel_name,
    COUNT(DISTINCT campaign_id) AS campaigns_count,
    SUM(orders_count) AS total_orders,
    SUM(revenue) AS total_revenue,
    SUM(spend) AS total_spend,
    ROUND(SUM(revenue) / NULLIF(SUM(orders_count), 0), 2) AS avg_order_amount,
    ROUND((SUM(revenue) - SUM(spend)) / NULLIF(SUM(spend), 0) * 100, 2) AS channel_roi_pct
FROM cdm.dm_sales_performance
GROUP BY channel_id, channel_name
ORDER BY total_revenue DESC;