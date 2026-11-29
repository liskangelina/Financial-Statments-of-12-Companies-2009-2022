# Financial Statements of Major Companies (2009–2023)

An end-to-end analytics project on annual financial statements of 12 large companies: raw CSV → data quality checks → star schema in **BigQuery SQL** → validated metrics → a 4-page **Looker Studio** dashboard.

**Live dashboard:** [Open dashboard](https://datastudio.google.com/reporting/6904f2aa-746a-46b1-b727-096703936afa)
*(Make sure sharing is set to "Anyone with the link can view".)*

![Dashboard overview](images/01_overview.png)
<!-- [ISI] Add screenshots of each page to /images and update the file names -->

---

## 1. Business questions

1. Which companies and sectors are the most profitable and the most stable?
2. Does a high ROE reflect better performance, or just leverage?
3. Can simple financial signals reveal distress before bankruptcy (Sears, PG&E)?
4. Are reported earnings backed by cash?
5. Is there evidence that US inflation affects profit margins?

## 2. Dataset

| Item | Detail |
|---|---|
| Source | [ISI] dataset name, link, and license |
| Size | 161 rows × 23 columns; one row per company-year |
| Companies | Apple, Microsoft, Alphabet, Amazon, NVIDIA, Intel, PayPal, AIG, Barclays, McDonald's, PG&E, Sears Holdings |
| Coverage | 2009–2023. Trend analysis uses **2009–2022** (159 rows); 2023 contains only Microsoft and NVIDIA |
| Panel is unbalanced | PayPal 2014–2022, Sears 2009–2018 |
| Units | Revenue, net income, equity, cash flow in **USD millions**; market cap in USD billions |
| Year definition | Calendar year in which the **fiscal year ends** (e.g. Apple FY ending 24 Sep 2022 → 2022; NVIDIA FY ending 30 Jan 2022 → 2022) |
| Barclays | Reported in GBP; the dataset converts to USD at a single rate (1.2369), verified for 2022 |

Main column groups: income statement (revenue, gross profit, net income, EBITDA), balance sheet (shareholder equity), cash flow (operating, investing, financing), ratios (current ratio, debt/equity, ROE, ROA, ROI, net profit margin), and US inflation rate.

## 3. Tech stack

- **Google BigQuery** (SQL): storage, cleaning, modelling, analysis, validation
- **Looker Studio**: dashboard
- **GitHub**: version control for all SQL scripts

> The project runs in the BigQuery sandbox (no billing). DML statements (`INSERT`/`UPDATE`) are not allowed, so log tables are created with `CREATE TABLE ... AS SELECT`. Sandbox tables expire after 60 days; every object can be rebuilt by running the scripts in `sql/` in order.

## 4. Architecture

```mermaid
flowchart LR
    A["CSV (161 rows)"] --> B["financials (raw)"]
    B --> C["stg_financials (view): cleaning, relabelling, flags"]
    C --> D["dim_company / dim_macro / fact_financials"]
    D --> E["v_metrics: derived metrics"]
    E --> F["dash_metrics: validated columns for the dashboard"]
    E --> G["rpt_* analysis tables"]
    F --> H["Looker Studio (4 pages)"]
    G --> H
```

Row count is 161 at every layer (checked automatically).

## 5. Repository structure

```
.
├── README.md
├── data/
│   └── Financial_Statements.csv        # [ISI] if the license allows
├── sql/
│   ├── 01_verify_load.sql
│   ├── 02_data_quality_checks.sql
│   ├── 03_staging_view.sql
│   ├── 04_star_schema.sql
│   ├── 05_metrics_view.sql
│   ├── 06_analysis_queries.sql          # sector profitability, ROE ranking, CAGR, DuPont, ...
│   ├── 07_warning_signals.sql
│   ├── 08_dash_metrics_view.sql
│   ├── 09_validation_checks.sql         # 26 automated checks
│   ├── 10_data_quality_log.sql
│   └── 11_spot_check_log.sql
├── images/                              # dashboard screenshots
└── docs/
    └── dashboard.pdf                    # PDF export of the 4 pages
```

## 6. How to reproduce

1. Create a BigQuery dataset (e.g. `finance_analysis`) and upload the CSV as table `financials` (use snake_case column names).
2. Replace the project/dataset name in the scripts, then run `sql/01` … `sql/11` in order.
3. In Looker Studio, connect `dash_metrics` plus the `rpt_*`, `warning_signals_v2`, `data_quality_log`, `spot_check_log` and `validation_results` tables.

## 7. Data quality and validation

**Automated checks.** 26 SQL checks (row counts per layer, unique company-year grain, key integrity, total revenue and net income reconciliation, expected NULLs) — **26/26 pass**.

**Findings log.** 19 findings recorded in `data_quality_log`: 11 flagged, 4 fixed, 2 OK, 1 confirmed, 1 left as is. Key examples:

| Finding | Decision |
|---|---|
| Inconsistent and inaccurate sector labels | Relabelled in staging (AIG → Insurance, Sears → Retail, Amazon → E-commerce, PG&E → Utilities) |
| Negative equity in 11 rows (McDonald's 2016–2022, Sears 2015–2018) | Flagged; excluded from ROE and debt/equity |
| Dataset ROE does not reconcile with net income ÷ equity in 7 rows (AIG, Barclays, Sears) | Barclays and AIG excluded from ROE rankings |
| Barclays gross profit equals revenue; EBITDA is 0 | Excluded from gross margin and EBITDA analysis |
| Net profit margin does not match net income ÷ revenue for 5 Barclays rows | Flagged |

**Spot check against filings.** Sample of company-years compared with Form 10-K / 20-F: Apple, Microsoft, Amazon, NVIDIA, Sears Holdings and Barclays matched (Barclays after GBP → USD conversion).
<!-- [ISI] Update this line once the remaining companies are checked (Alphabet, Intel, PayPal, AIG, McDonald's, PG&E). -->

## 8. Key findings (2009–2022)

1. **IT and McDonald's lead on profitability and stability.** Average net margin: Microsoft 26.9%, Alphabet 22.9%, McDonald's 22.7%, Apple 22.5% (IT sector 24.1%).
2. **Amazon grew fastest but with thin margins.** Revenue CAGR 26.4% against an average net margin of 2.4%.
3. **Apple's 197% ROE is mostly leverage.** ROE rose from 26.0% (2009) to 197.0% (2022) while ROA moved from 17.3% to 28.3%; about three quarters of the ROE increase comes from a higher equity multiplier (shrinking equity), not from higher margins.
4. **Sears declined gradually, PG&E was hit suddenly.** Sears: revenue fell nine years in a row, operating cash flow was negative seven years in a row (2012–2018), equity turned negative in 2015, and it reached 3–4 warning signals for seven consecutive years. PG&E: margin fell to −40.9% (2018) and −44.7% (2019) with no clear early warning in the data (one signal in 2019).
5. **Earnings are generally backed by cash.** No non-financial company had a profitable year with operating cash flow below 0.8× net income.
6. **No robust link between inflation and margins.** Apple (0.67) and Microsoft (0.61) show the highest correlations, but they weaken once 2021–2022 are excluded and rest on only 14 data points.

## 9. Dashboard pages

| Page | Content |
|---|---|
| Overview | Coverage and KPIs, revenue growth index, revenue CAGR, sector composition |
| Profitability and Efficiency | Company comparison table, margin vs volatility by sector, margin heatmap, ROE vs ROA |
| Risk and Cash Flow | Distress KPIs, warning-signal heatmap, Sears vs PG&E case study, cash conversion, inflation correlation |
| Methodology and Data Quality | Pipeline, data quality log, spot checks, assumptions |

## 10. Methodology decisions

- Banks and insurers (Barclays, AIG) are kept in the data but excluded from metrics that are not comparable (gross margin, EBITDA margin, ROE, cash conversion, warning signals).
- ROE and debt/equity are shown only when equity is positive.
- Medians are used where outliers distort averages (ROE, growth, cash conversion). Looker Studio returns the upper middle value when the number of observations is even.
- Cash conversion is computed only for profitable years.
- Warning signals: net loss, negative operating cash flow, revenue decline, and negative equity combined with a loss.

## 11. Limitations

- Only 12 companies and 9–14 years each; seven of nine sectors contain a single company, so "sector" findings are largely company findings.
- Two distressed companies (Sears, PG&E) are in the sample, which introduces selection bias.
- The warning rules were designed after outcomes were known, and there are only two failure cases. They are illustrative, not predictive.
- The spot check covers a sample of company-years, not the full dataset.
- Total assets, debt and capex are not in the dataset; DuPont assets are estimated as net income ÷ ROA.
- Correlations use 9–14 yearly points and are indicative only.

## 12. Skills demonstrated

SQL (CTEs, window functions, `QUALIFY`, views, star schema), data profiling and quality management, financial ratio analysis (DuPont, cash conversion, CAGR), data validation against primary sources, dashboard design, and documentation of assumptions.

## 13. Possible next steps

- Complete the spot check for all 12 companies.
- Add more companies and sectors to reduce single-company sectors.
- Add total assets, debt and capex for richer solvency analysis.
- Schedule the SQL pipeline (e.g. BigQuery scheduled queries) once billing is enabled.

## Author

[ISI] Your name · [LinkedIn](https://www.linkedin.com/) · [Email]
