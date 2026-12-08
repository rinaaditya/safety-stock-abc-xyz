-- Step 1: Which SKUs should get a stock policy?

-- Query A: How many parent SKUs are there, by status?
SELECT status,
       COUNT(*) AS skus,
       COUNT(NULLIF(launch_date, ''))      AS launched_after_jan_2023,
       COUNT(NULLIF(discontinue_date, '')) AS has_discontinue_date
FROM products
GROUP BY status;

-- Query B: When were SKUs launched or discontinued?
SELECT status,
       CASE WHEN NULLIF(launch_date, '')      IS NOT NULL THEN 'Launched '     || strftime('%Y', launch_date)
            WHEN NULLIF(discontinue_date, '') IS NOT NULL THEN 'Discontinued ' || strftime('%Y', discontinue_date)
            ELSE 'Existing range'
       END AS lifecycle,
       COUNT(*) AS skus
FROM products
GROUP BY status, lifecycle
ORDER BY status, lifecycle;

-- Query C: How much stock do the discontinued SKUs still hold?
SELECT strftime('%Y', p.discontinue_date) AS year_discontinued,
       COUNT(DISTINCT p.parent_sku) AS skus,
       COUNT(DISTINCT CASE WHEN i.closing_on_hand > 0 THEN p.parent_sku END) AS skus_with_stock,
       SUM(i.closing_on_hand) AS units_on_hand
FROM products p
JOIN inventory_weekly i ON p.parent_sku = i.parent_sku
WHERE p.status = 'Discontinued'
  AND i.week_start = (SELECT MAX(week_start) FROM inventory_weekly)
GROUP BY year_discontinued;

-- Query D: Are there still open POs for discontinued SKUs?
SELECT po.po_status,
       COUNT(*) AS pos,
       SUM(CASE WHEN po.order_date > p.discontinue_date THEN 1 ELSE 0 END) AS ordered_after_discontinue,
       SUM(po.ordered_qty - po.qty_received_to_date) AS units_still_to_come,
       MIN(po.order_date) AS oldest_order,
       MAX(po.order_date) AS newest_order
FROM purchase_orders po
JOIN products p ON po.parent_sku = p.parent_sku
WHERE p.status = 'Discontinued'
  AND po.po_status <> 'Received'
GROUP BY po.po_status;

-- Query E: How much usable sales history does each active SKU have in the last 52 weeks?
WITH last_52 AS (
    SELECT d.parent_sku,
           COUNT(*)             AS weeks_in_data,
           SUM(d.total_units)   AS units_sold,
           SUM(d.stockout_week) AS stockout_weeks
    FROM demand_weekly d
    JOIN products p ON d.parent_sku = p.parent_sku
    WHERE p.status = 'Active'
      AND d.week_start > date((SELECT MAX(week_start) FROM demand_weekly), '-364 days')
    GROUP BY d.parent_sku
)
SELECT COUNT(*)                                                       AS active_skus,
       SUM(CASE WHEN weeks_in_data = 52 THEN 1 ELSE 0 END)            AS full_52_weeks,
       SUM(CASE WHEN weeks_in_data < 52 THEN 1 ELSE 0 END)            AS less_than_52_weeks,
       SUM(CASE WHEN units_sold = 0 THEN 1 ELSE 0 END)                AS no_sales_at_all,
       SUM(CASE WHEN weeks_in_data - stockout_weeks < 26 THEN 1 ELSE 0 END) AS under_26_clean_weeks,
       MAX(stockout_weeks)                                            AS most_stockout_weeks
FROM last_52;

-- Query F: Which active SKUs have too little usable history?
WITH last_52 AS (
    SELECT d.parent_sku,
           COUNT(*)             AS weeks_in_data,
           SUM(d.total_units)   AS units_sold,
           SUM(d.stockout_week) AS stockout_weeks
    FROM demand_weekly d
    JOIN products p ON d.parent_sku = p.parent_sku
    WHERE p.status = 'Active'
      AND d.week_start > date((SELECT MAX(week_start) FROM demand_weekly), '-364 days')
    GROUP BY d.parent_sku
)
SELECT l.parent_sku,
       p.product_type,
       p.launch_date,
       l.weeks_in_data,
       l.stockout_weeks,
       l.weeks_in_data - l.stockout_weeks AS clean_weeks,
       l.units_sold
FROM last_52 l
JOIN products p ON l.parent_sku = p.parent_sku
WHERE l.weeks_in_data < 52
   OR l.units_sold = 0
   OR l.weeks_in_data - l.stockout_weeks < 26
ORDER BY clean_weeks, l.units_sold;

-- Query G: Save the scope rules as a view
CREATE VIEW sku_scope AS
WITH last_52 AS (
    SELECT d.parent_sku,
           COUNT(*)             AS weeks_in_data,
           SUM(d.total_units)   AS units_sold,
           SUM(d.stockout_week) AS stockout_weeks
    FROM demand_weekly d
    JOIN products p ON d.parent_sku = p.parent_sku
    WHERE p.status = 'Active'
      AND d.week_start > date((SELECT MAX(week_start) FROM demand_weekly), '-364 days')
    GROUP BY d.parent_sku
)
SELECT parent_sku,
       weeks_in_data,
       stockout_weeks,
       weeks_in_data - stockout_weeks AS clean_weeks,
       units_sold,
       CASE WHEN stockout_weeks = weeks_in_data                                THEN 'Exclude: out of stock all year'
            WHEN weeks_in_data < 52 AND weeks_in_data - stockout_weeks < 26    THEN 'Exclude: too new'
            WHEN weeks_in_data - stockout_weeks < 26                           THEN 'Use product-type variation'
            ELSE                                                                    'Full calculation'
       END AS scope
FROM last_52;

-- Query H: How many SKUs fall under each scope rule?
SELECT scope,
       COUNT(*)        AS skus,
       SUM(units_sold) AS units_sold_last_52_weeks
FROM sku_scope
GROUP BY scope
ORDER BY skus DESC;

-- Step 2: ABC, which SKUs bring in most of the revenue?

-- Query I: Revenue per in-scope SKU, last 52 weeks (both channels)
SELECT s.parent_sku,
       sc.scope,
       ROUND(SUM(s.net_sales_eur), 0) AS revenue_eur
FROM sales_clean s
JOIN sku_scope sc ON s.parent_sku = sc.parent_sku
WHERE s.week_start > date((SELECT MAX(week_start) FROM sales_clean), '-364 days')
  AND sc.scope NOT LIKE 'Exclude%'
GROUP BY s.parent_sku, sc.scope
ORDER BY revenue_eur DESC;

-- Query J: Each SKU's share of revenue, and the running total from biggest to smallest
WITH revenue AS (
    SELECT s.parent_sku,
           SUM(s.net_sales_eur) AS revenue_eur
    FROM sales_clean s
    JOIN sku_scope sc ON s.parent_sku = sc.parent_sku
    WHERE s.week_start > date((SELECT MAX(week_start) FROM sales_clean), '-364 days')
      AND sc.scope NOT LIKE 'Exclude%'
    GROUP BY s.parent_sku
)
SELECT parent_sku,
       ROUND(revenue_eur, 0) AS revenue_eur,
       ROUND(100.0 * revenue_eur / SUM(revenue_eur) OVER (), 2) AS pct_of_revenue,
       ROUND(100.0 * SUM(revenue_eur) OVER (ORDER BY revenue_eur DESC)
                   / SUM(revenue_eur) OVER (), 1) AS cumulative_pct
FROM revenue
ORDER BY revenue_eur DESC;

-- Query K: Save the ABC class of each SKU as a view
CREATE VIEW sku_abc AS
WITH revenue AS (
    SELECT s.parent_sku,
           SUM(s.net_sales_eur) AS revenue_eur
    FROM sales_clean s
    JOIN sku_scope sc ON s.parent_sku = sc.parent_sku
    WHERE s.week_start > date((SELECT MAX(week_start) FROM sales_clean), '-364 days')
      AND sc.scope NOT LIKE 'Exclude%'
    GROUP BY s.parent_sku
),
running AS (
    SELECT parent_sku,
           revenue_eur,
           100.0 * SUM(revenue_eur) OVER (ORDER BY revenue_eur DESC)
                 / SUM(revenue_eur) OVER () AS cumulative_pct
    FROM revenue
)
SELECT parent_sku,
       revenue_eur,
       cumulative_pct,
       CASE WHEN cumulative_pct <= 80 THEN 'A'
            WHEN cumulative_pct <= 95 THEN 'B'
            ELSE 'C'
       END AS abc_class
FROM running;

-- Query L: How many SKUs and how much revenue in each ABC class?
SELECT abc_class,
       COUNT(*) AS skus,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_of_skus,
       ROUND(SUM(revenue_eur), 0) AS revenue_eur,
       ROUND(100.0 * SUM(revenue_eur) / SUM(SUM(revenue_eur)) OVER (), 1) AS pct_of_revenue
FROM sku_abc
GROUP BY abc_class
ORDER BY abc_class;

-- Query M: How does ABC (revenue) compare with the existing sales class (margin)?
SELECT p.sales_class,
       COUNT(*) AS skus,
       SUM(CASE WHEN a.abc_class = 'A' THEN 1 ELSE 0 END) AS a_skus,
       SUM(CASE WHEN a.abc_class = 'B' THEN 1 ELSE 0 END) AS b_skus,
       SUM(CASE WHEN a.abc_class = 'C' THEN 1 ELSE 0 END) AS c_skus
FROM sku_abc a
JOIN products p ON a.parent_sku = p.parent_sku
GROUP BY p.sales_class
ORDER BY p.sales_class;
