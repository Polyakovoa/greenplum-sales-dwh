# Greenplum Sales & Marketing DWH

Учебный DWH-проект на базе **Greenplum Database 7** (Docker: 1 координатор + 2 primary-сегмента) для анализа продаж и маркетинговых кампаний.

**Автор:** Поляков Олег Андреевич (группа М25-555, НИЯУ МИФИ)

## Архитектура

Проект реализует классический трёхслойный пайплайн данных **STG → DDS → CDM**:

- **`stg`** — сырые данные (`customers`, `channels`, `campaigns`, `orders`, `order_items`), генерация через `generate_series`, `random()`, `CASE`.
- **`dds`** — звёздная схема из измерений (`dim_customers`, `dim_channels`, `dim_campaigns`) и фактов (`fact_orders`, `fact_order_items`) со служебными атрибутами `load_dt` и `load_src`. Формат фактов: `Append-Optimized` + `zstd`, партиционирование `fact_orders` по `order_dt`.
- **`cdm`** — аналитическая витрина `cdm.dm_sales_performance` (агрегаты по дате, кампании и каналу для статуса `completed`, расчёт `revenue`, `spend`, `new_customers`, `roi`).

## Структура репозитория

```text
├── sql/
│   ├── 01_dwh_build.sql         # Схемы, таблицы STG/DDS, генерация и загрузка, ANALYZE
│   ├── 02_cdm_load.sql          # Создание, наполнение и ANALYZE витрины cdm.dm_sales_performance
│   └── 03_business_reports.sql  # 4 бизнес-отчёта на базе витрины
├── docs/
│   └── report.md                # Итоговый отчёт (архитектура, метрики, оптимизация, data skew)
└── README.md
```

## Ключевые результаты оптимизации

- **Устранение перекоса (Data Skew):** после смены ключа дистрибуции `cdm.dm_sales_performance` с `campaign_id` на составной `(report_dt, campaign_id)` и `REORGANIZE = true` распределение по 2 сегментам выровнялось с `364 / 53` до `190 / 227` строк.
- **Partition Pruning:** при фильтрации `dds.fact_orders` за 1 месяц `GPORCA` сканирует `1 (out of 13)` партицию.
- **Контроль качества:** полное совпадение между `dds.fact_orders (completed)` и `cdm.dm_sales_performance` (`443` заказа на сумму `4 619 030.61`).

## Быстрый старт

```bash
# 1. Запуск контейнера Greenplum 7
docker run --name greenplum-container -p 5432:5432 -d andruche/greenplum:7

# 2. Вход в контейнер (Git Bash на Windows: //bin/bash)
docker exec -it --user gpadmin greenplum-container //bin/bash
source /usr/local/gpdb/greenplum_path.sh
export COORDINATOR_DATA_DIRECTORY=/data/coordinator/gpsne-1

# 3. Создание БД и подключение
psql -p 5432 -d postgres
```

Внутри `psql`:
```sql
CREATE DATABASE sales_marketing;
\c sales_marketing
```

Затем последовательно выполните скрипты:
1. `sql/01_dwh_build.sql`
2. `sql/02_cdm_load.sql`
3. `sql/03_business_reports.sql`

Подробное описание архитектуры, расчёта метрик и планов `EXPLAIN ANALYZE` — в [`docs/report.md`](docs/report.md).