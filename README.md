# Greenplum Sales & Marketing DWH

![Greenplum](https://img.shields.io/badge/Greenplum-7.0-00877A?style=flat-square&logo=postgresql&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-2496ED?style=flat-square&logo=docker&logoColor=white)
![SQL](https://img.shields.io/badge/SQL-MPP-4479A1?style=flat-square)
![Architecture](https://img.shields.io/badge/DWH-STG%20%E2%86%92%20DDS%20%E2%86%92%20CDM-orange?style=flat-square)

Аналитическое хранилище данных (DWH) на базе **Greenplum Database 7** (Docker: 1 координатор + 2 primary-сегмента) для сквозного анализа продаж и эффективности маркетинговых кампаний (ROI, CAC, освоение бюджета).

В проекте реализованы полный цикл **STG → DDS → CDM**, проектирование физической модели под MPP-архитектуру, диагностика и устранение перекоса данных (**data skew**), а также проверка планов выполнения в оптимизаторе **GPORCA**.

## Архитектура данных

```mermaid
flowchart LR
    subgraph STG["STG (Staging · HEAP)"]
        direction TB
        s1[customers / channels / campaigns]
        s2[orders - partitioned by order_dt]
        s3[order_items]
    end

    subgraph DDS["DDS (Star Schema · AO + zstd)"]
        direction TB
        d1["dim_customers (by customer_id)<br/>dim_channels / dim_campaigns (REPLICATED)"]
        d2["fact_orders (by order_id, partitioned)<br/>fact_order_items (by order_id)"]
    end

    subgraph CDM["CDM (Data Mart · AO + zstd)"]
        c1["dm_sales_performance<br/>DISTRIBUTED BY (report_dt, campaign_id)"]
    end

    subgraph BI["Аналитика"]
        b1["4 бизнес-отчёта:<br/>ROI · Бюджет · Новые клиенты · Каналы"]
    end

    STG --> DDS --> CDM --> BI
```

### Ключевые проектные решения
- **Дистрибуция:** малые справочники (`channels`, `campaigns`) — `DISTRIBUTED REPLICATED` (исключает сетевую пересылку при `JOIN`); `orders` / `fact_orders` и `order_items` / `fact_order_items` — колокация по `order_id`.
- **Хранение:** `HEAP` для `stg` и измерений; `Append-Optimized` со сжатием `zstd` (`level=2`) для таблиц фактов и витрины.
- **Партиционирование:** `stg.orders` и `dds.fact_orders` партиционированы по `order_dt` (помесячно, `RANGE`).
- **Data Lineage:** служебные поля `load_dt` и `load_src` во всех таблицах слоя `dds`.

## Оптимизация и контроль качества

| Показатель | До оптимизации | После оптимизации |
|---|---|---|
| Распределение `cdm.dm_sales_performance` (seg0 / seg1) | `364 / 53` (~7:1, ключ `campaign_id`) | `190 / 227` (~1:1, ключ `report_dt, campaign_id`) |
| Распределение `dds.fact_orders` (seg0 / seg1) | — | `302 / 298` |
| Распределение `dds.fact_order_items` (seg0 / seg1) | — | `1019 / 981` |
| Partition Pruning (`dds.fact_orders`, фильтр за 1 мес.) | — | `1 (out of 13)` партиция (`GPORCA`) |
| Сверка `dds.fact_orders (completed)` vs `cdm` | — | `443` заказа / `4 619 030.61` (100% совпадение) |

## Структура репозитория

```text
├── sql/
│   ├── 01_dwh_build.sql         # Схемы, таблицы STG/DDS, генерация и загрузка, ANALYZE
│   ├── 02_cdm_load.sql          # Создание, наполнение и ANALYZE витрины cdm.dm_sales_performance
│   └── 03_business_reports.sql  # 4 бизнес-отчёта на базе витрины
├── docs/
│   └── report.md                # Подробный отчёт (архитектура, метрики, EXPLAIN ANALYZE)
└── README.md
```

## Быстрый старт

```bash
# 1. Запуск контейнера Greenplum 7
docker run --name greenplum-container -p 5432:5432 -d andruche/greenplum:7

# 2. Вход в контейнер (в Git Bash на Windows используйте //bin/bash)
docker exec -it --user gpadmin greenplum-container //bin/bash
source /usr/local/gpdb/greenplum_path.sh
export COORDINATOR_DATA_DIRECTORY=/data/coordinator/gpsne-1

# 3. Проверка кластера и подключение к psql
gpstate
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

---

**Автор:** Поляков Олег Андреевич · [GitHub](https://github.com/Polyakovoa)
