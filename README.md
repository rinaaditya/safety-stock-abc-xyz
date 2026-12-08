# How much safety stock does each SKU need?

Inventory segmentation (ABC/XYZ) and safety stock sizing in SQL and Python for a weekly replenishment routine.

Work in progress. This README grows with each step.

## The data

A simulated dataset of a fictional Dutch e-commerce company, *Kanaal Electric B.V.*, selling electrical installation components. No real company data is used. It is the same company as in [forecast-accuracy-sql](https://github.com/rinaaditya/forecast-accuracy-sql), [forecast-modelling-python](https://github.com/rinaaditya/forecast-modelling-python) and [supplier-delivery-sql](https://github.com/rinaaditya/supplier-delivery-sql).

Full table descriptions: [`DATA_DICTIONARY.md`](DATA_DICTIONARY.md)

## Company rules

- ABC by revenue over the last 52 weeks, both channels: A = first 80% of revenue, B = next 15%, C = last 5%.
- XYZ by the coefficient of variation of weekly demand (standard deviation ÷ average): X below 0.5, Y 0.5–1.0, Z above 1.0.
- Service level: A = 98%, B = 95%, C = 95%.
- Weekly review period.
- Scope: active SKUs only. SKUs out of stock all year are left out and checked manually. New SKUs need at least 26 clean (non-stockout) weeks. SKUs with fewer than 26 clean weeks but real sales use the variation of their product type.

## Progress

| Step | Tool | Question | Status |
|---|---|---|---|
| 1 | SQL | Which SKUs should get a stock policy? | Done |
| 2 | SQL | ABC: which SKUs bring in most of the revenue? | Done |
| 3 | Python | XYZ: whose weekly demand is steady and whose jumps around? | Next |
| 4 | Python | How do ABC and XYZ combine? | |
| 5 | Python | How much safety stock does each SKU need? | |
| 6 | Python | How does that compare with the stock we hold? | |
| 7 | Python | What does the outdated planned lead time do to safety stock? | |

## First findings

- 444 of 460 active SKUs are in scope. 14 active SKUs were out of stock for all 52 weeks and sold almost nothing; they need a reorder-or-discontinue decision rather than a safety stock.
- The 38 discontinued SKUs still hold about 27,700 units, and 12 of their POs are still open.
- A = 159 SKUs (36%) with 80% of revenue; B = 124 SKUs with 15%; C = 161 SKUs with 5%.
- Revenue and margin do not line up: a third of the A SKUs are low-margin class 4, and almost half of the highest-margin SKUs are C.
