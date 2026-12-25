# Отчёт по итоговому проекту Greenplum: DWH для анализа продаж и маркетинговых кампаний

**Исполнитель:** студент группы М25-555 Поляков Олег Андреевич  
**Учебное заведение:** НИЯУ МИФИ  
**Дисциплина:** Аналитические базы данных и хранилища  
**СУБД:** Greenplum Database 7 (Docker: 1 координатор + 2 primary-сегмента)  
**База данных:** `sales_marketing`

---

## 1. Описание проекта
В рамках итогового проекта разработано и развёрнуто распределённое аналитическое хранилище данных (DWH) на базе MPP-СУБД Greenplum 7 для анализа эффективности продаж и маркетинговых кампаний. Решение реализует полный цикл обработки данных **STG → DDS → CDM**: от генерации и загрузки сырых данных до формирования аналитической витрины, бизнес-отчётов и оптимизации физических структур хранения.

## 2. Цель и задачи проекта
**Цель проекта:** построить воспроизводимое, масштабируемое хранилище данных в Greenplum для расчёта ключевых маркетинговых и коммерческих показателей (выручка, затраты, ROI, привлечение новых клиентов) и обосновать принятые архитектурные решения.

**Задачи проекта:**
1. Спроектировать и создать три слоя хранилища: `stg` (сырые данные), `dds` (измерения и факты со служебными полями `load_dt` и `load_src`), `cdm` (витрина данных).
2. Выбрать и обосновать форматы хранения (`HEAP` / `Append-Optimized` со сжатием `zstd`), ключи распределения (`DISTRIBUTED BY` / `REPLICATED`) и партиционирование таблиц.
3. Наполнить слой `stg` сгенерированными тестовыми данными (клиенты, каналы, кампании, заказы с разными статусами и товарные позиции).
4. Реализовать перенос и очистку данных из `stg` в `dds`, а затем построить витрину `cdm.dm_sales_performance` только по завершённым заказам (`completed`).
5. Подготовить 4 бизнес-отчёта на основе витрины: топ кампаний по ROI, сравнение затрат и бюджета, анализ новых клиентов и отчёт по рекламным каналам.
6. Провести оптимизацию: собрать статистику (`ANALYZE`), выявить и устранить перекос данных (data skew), проанализировать планы выполнения запросов через `EXPLAIN ANALYZE` (`GPORCA`).

## 3. Архитектура и слои хранилища
В локальном кластере Greenplum Database 7 развёрнута база данных `sales_marketing` с трёхслойной архитектурой **STG → DDS → CDM**:
- **`stg` (Staging):** хранит сырые данные источников (`customers`, `channels`, `campaigns`, `orders`, `order_items`). Объём сгенерированных данных: 100 клиентов, 4 рекламных канала, 10 кампаний, 600 заказов (443 `completed`, 143 `cancelled`, 14 `returned`) и 2000 товарных позиций.
- **`dds` (Detail Data Store):** реализована звёздная схема из измерений (`dim_customers`, `dim_channels`, `dim_campaigns`) и фактов (`fact_orders`, `fact_order_items`). Во все таблицы добавлены служебные атрибуты `load_dt` и `load_src` для отслеживания происхождения данных (data lineage).
- **`cdm` (Common Data Mart):** содержит витрину `cdm.dm_sales_performance` в гранулярности «дата × кампания × канал» с предрассчитанными бизнес-метриками для отчётности.

## 4. Проектные решения: хранение, дистрибуция и партиционирование
- **Формат хранения:** для слоя `stg` и небольших таблиц измерений выбран `HEAP` (по умолчанию). Для фактовых таблиц `dds.fact_orders`, `dds.fact_order_items` и витрины `cdm.dm_sales_performance` использован `Append-Optimized` (`appendoptimized = true`) со сжатием `zstd` (`compresslevel = 2`) для экономии места и снижения дискового I/O при аналитическом чтении.
- **Стратегии распределения:**
  - Малые справочники `channels` (4 строки) и `campaigns` (10 строк) настроены как `DISTRIBUTED REPLICATED`, что исключает сетевые пересылки при `JOIN`.
  - `customers` / `dim_customers` распределены по `customer_id`.
  - `orders` / `fact_orders` и `order_items` / `fact_order_items` распределены по единому ключу `order_id` для колокации строк и локального выполнения соединений.
  - `cdm.dm_sales_performance` распределена по составному ключу `(report_dt, campaign_id)`.
- **Партиционирование:** таблицы `stg.orders` и `dds.fact_orders` партиционированы по `order_dt` (помесячно на 2026 год, `PARTITION BY RANGE`, с резервной `DEFAULT PARTITION other_dates`).

## 5. Бизнес-логика метрик витрины `cdm.dm_sales_performance`
В расчёт включаются только заказы со статусом `order_status = 'completed'`. Сверка с `dds.fact_orders` показала полное совпадение: **443 заказа** на общую сумму **4 619 030.61**.
- `orders_count`, `customers_count` — `COUNT(DISTINCT order_id)` и `COUNT(DISTINCT customer_id)`.
- `revenue = order_amount` — сумма завершённых заказов за дату по кампании.
- `avg_order_amount` — `ROUND(order_amount / NULLIF(orders_count, 0), 2)`.
- `new_customers` — число клиентов, для которых дата заказа совпадает с их первой датой завершённого заказа (`MIN(order_dt)`).
- `spend` — дневная доля бюджета кампании: `ROUND(campaign_budget / NULLIF((end_dt - start_dt + 1), 0), 2)`.
- `roi` — возврат на инвестиции в процентах: `ROUND((revenue - spend) / NULLIF(spend, 0) * 100, 2)`.

## 6. Оптимизация, устранение перекоса и анализ планов (`GPORCA`)
1. **Сбор статистики:** после загрузки данных выполнена команда `ANALYZE` по всем ключевым таблицам слоёв `dds` и `cdm`.
2. **Устранение перекоса данных (Data Skew):**
   - В `dds.fact_orders` распределение по сегментам 0/1 составило **302 / 298** строк (равномерно).
   - В `dds.fact_order_items` — **1019 / 981** строк (равномерно).
   - Первоначально витрина `cdm.dm_sales_performance` была распределена по `campaign_id`, что дало перекос **364 / 53** строк (~7:1) из-за низкой кардинальности ключа (10 кампаний на 2 сегмента). После смены ключа на составной **`(report_dt, campaign_id)`** и выполнения `SET WITH (REORGANIZE = true)` распределение выровнялось до **190 / 227** строк.
3. **Результаты `EXPLAIN ANALYZE`:**
   - Запрос к `cdm.dm_sales_performance` с группировкой по `campaign_id, campaign_name` выполнился оптимизатором `GPORCA` за **1.459 ms** с локальным `HashAggregate` и финальным `Gather Motion 2:1` (без `Redistribute Motion`).
   - Запрос к партиционированной `dds.fact_orders` с фильтром за март 2026 выполнился за **12.586 ms**; сработало отсечение партиций (`Partition Pruning`): `Number of partitions to scan: 1 (out of 13)`. Оператор `Redistribute Motion 2:2` по `order_dt` возник из-за несовпадения ключа группировки с ключом распределения `order_id`.

## 7. Порядок воспроизведения проекта

### 7.1. Запуск Docker-контейнера с Greenplum 7
В терминале (PowerShell, Terminal или Git Bash/MINGW64 на Windows):
```bash
# 1. Запускаем контейнер с Greenplum 7
docker run --name greenplum-container -p 5432:5432 -d andruche/greenplum:7

# 2. Проверяем, что контейнер имеет статус Up
docker ps

# 3. Заходим внутрь контейнера под пользователем gpadmin
# (в Git Bash/MINGW64 на Windows используется //bin/bash вместо /bin/bash)
docker exec -it --user gpadmin greenplum-container //bin/bash
```

### 7.2. Инициализация окружения и проверка кластера
Внутри контейнера (`gpadmin@<container_id>:/$`):
```bash
source /usr/local/gpdb/greenplum_path.sh
export COORDINATOR_DATA_DIRECTORY=/data/coordinator/gpsne-1

# Убеждаемся, что Coordinator instance = Active и работают 2 primary-сегмента
gpstate
```

### 7.3. Создание базы данных `sales_marketing`
Подключаемся к `psql` и создаём базу данных:
```bash
psql -p 5432 -d postgres
```
Внутри консоли `psql` (после `\c sales_marketing` обязательно нажать Enter, чтобы приглашение сменилось на `sales_marketing=#`):
```sql
CREATE DATABASE sales_marketing;
\c sales_marketing
```

### 7.4. Запуск скриптов проекта
Выполнить SQL-файлы строго в указанном порядке (через `\i /путь/к/файлу.sql` или копированием в `psql`):
1. **`01_dwh_build.sql`** — создание схем `stg`, `dds`, `cdm`, таблиц, генерация данных в `stg`, загрузка `dds`, сбор статистики `ANALYZE` по `dds`.
2. **`02_cdm_load.sql`** — создание и наполнение витрины `cdm.dm_sales_performance` (только по заказам со статусом `completed`), сбор статистики `ANALYZE` по витрине.
3. **`03_business_reports.sql`** — выполнение 4 обязательных бизнес-отчётов на базе витрины `cdm.dm_sales_performance`.

### 7.5. Контрольная проверка после воспроизведения
```sql
-- Проверка количества строк в слоях STG и DDS
SELECT 'stg.customers' AS tbl, COUNT(*) FROM stg.customers
UNION ALL SELECT 'stg.channels', COUNT(*) FROM stg.channels
UNION ALL SELECT 'stg.campaigns', COUNT(*) FROM stg.campaigns
UNION ALL SELECT 'stg.orders', COUNT(*) FROM stg.orders
UNION ALL SELECT 'stg.order_items', COUNT(*) FROM stg.order_items
UNION ALL SELECT 'dds.dim_customers', COUNT(*) FROM dds.dim_customers
UNION ALL SELECT 'dds.dim_channels', COUNT(*) FROM dds.dim_channels
UNION ALL SELECT 'dds.dim_campaigns', COUNT(*) FROM dds.dim_campaigns
UNION ALL SELECT 'dds.fact_orders', COUNT(*) FROM dds.fact_orders
UNION ALL SELECT 'dds.fact_order_items', COUNT(*) FROM dds.fact_order_items;

-- Сверка завершённых заказов между DDS и витриной CDM
SELECT 'dds.fact_orders (completed)' AS src, COUNT(*) AS orders_cnt, SUM(order_amount) AS total_amount
FROM dds.fact_orders WHERE order_status = 'completed'
UNION ALL
SELECT 'cdm.dm_sales_performance', SUM(orders_count), SUM(order_amount)
FROM cdm.dm_sales_performance;
```