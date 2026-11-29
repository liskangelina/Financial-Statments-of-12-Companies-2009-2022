-- Langkah 1. Verifikasi hasil load
SELECT COUNT(*) AS n_rows,
       COUNT(DISTINCT company) AS n_company,
       MIN(year) AS min_year,
       MAX(year) AS max_year
FROM `portodataanalyst.finance_analysis.financials`;


-- Langkah 2. Data quality check
-- 2a. Cakupan tahun per perusahaan
SELECT company, category, COUNT(*) AS n_years,
       MIN(year) AS first_yr, MAX(year) AS last_yr
FROM `portodataanalyst.finance_analysis.financials`
GROUP BY company, category
ORDER BY company;

-- 2b. Duplikat pada grain (company, year) -> harus 0 baris
SELECT company, year, COUNT(*) AS c
FROM `portodataanalyst.finance_analysis.financials`
GROUP BY company, year
HAVING c > 1;

-- 2c. Jumlah NULL per kolom (hanya market_cap PYPL 2014 yang diharapkan)
SELECT
  COUNTIF(market_cap_b_USD IS NULL) AS null_mcap,
  COUNTIF(revenue IS NULL) AS null_revenue,
  COUNTIF(net_income IS NULL) AS null_net_income,
  COUNTIF(shareholder_equity IS NULL) AS null_equity
FROM `portodataanalyst.finance_analysis.financials`;

-- 2d. Rekonsiliasi: net_profit_margin vs hitung ulang
SELECT company, year, net_profit_margin,
       ROUND(SAFE_DIVIDE(net_income, revenue) * 100, 2) AS npm_calc
FROM `portodataanalyst.finance_analysis.financials`
WHERE ABS(net_profit_margin - SAFE_DIVIDE(net_income, revenue) * 100) > 1
ORDER BY company, year;

-- 2e. Nilai tidak wajar: equity negatif / revenue <= 0
SELECT company, year, shareholder_equity, debt_equity_ratio, roe
FROM `portodataanalyst.finance_analysis.financials`
WHERE shareholder_equity <= 0 OR revenue <= 0;

-- 2f. Konsistensi kategori (kita tahu ada 'Bank' vs 'BANK')
SELECT category, COUNT(*) AS n, STRING_AGG(DISTINCT company) AS companies
FROM `portodataanalyst.finance_analysis.financials`
GROUP BY category ORDER BY category;

-- 2g. Outlier ROE (z-score > 3)
SELECT company, year, roe,
       ROUND((roe - AVG(roe) OVER()) / STDDEV(roe) OVER(), 2) AS z
FROM `portodataanalyst.finance_analysis.financials`
QUALIFY ABS(z) > 3
ORDER BY ABS(z) DESC;


--Langkah 3. Staging (cleaning)
CREATE OR REPLACE VIEW `portodataanalyst.finance_analysis.stg_financials` AS
SELECT
  year,
  UPPER(TRIM(company)) AS company_stock,
  CASE ticker_raw
    WHEN 'AAPL'  THEN 'Apple'
    WHEN 'MSFT'  THEN 'Microsoft'
    WHEN 'GOOG'  THEN 'Alphabet'
    WHEN 'AMZN'  THEN 'Amazon'
    WHEN 'NVDA'  THEN 'NVIDIA'
    WHEN 'INTC'  THEN 'Intel'
    WHEN 'PYPL'  THEN 'PayPal'
    WHEN 'AIG'   THEN 'AIG'
    WHEN 'BCS'   THEN 'Barclays'
    WHEN 'MCD'   THEN "McDonald's"
    WHEN 'PCG'   THEN 'PG&E'
    WHEN 'SHLDQ' THEN 'Sears Holdings'
  END AS company_name,
  CASE
    WHEN UPPER(TRIM(company)) = 'AIG'  THEN 'Insurance'
    WHEN UPPER(TRIM(category)) = 'BANK' THEN 'Bank'
    WHEN UPPER(TRIM(category)) = 'ELEC' THEN 'Electronics'
    WHEN UPPER(TRIM(category)) = 'FOOD' THEN 'Food'
    WHEN UPPER(TRIM(category)) = 'IT'   THEN 'IT'
    WHEN UPPER(TRIM(company)) = 'SHLDQ'   THEN 'Retail'
    WHEN UPPER(TRIM(company)) = 'AMZN'   THEN 'E-commerce'
    WHEN UPPER(TRIM(company)) = 'PCG'   THEN 'Utilities'
    ELSE TRIM(category)
  END AS sektor,
  market_cap_b_USD AS market_cap_b_usd,
  revenue, gross_profit, net_income, earning_per_share, ebitda,
  shareholder_equity, operating_cash_flow, investing_cash_flow, financing_cash_flow,
  current_ratio, debt_equity_ratio, roe, roa, roi, net_profit_margin,
  free_cash_flow_per_share, return_on_tangible_equity,
  number_of_employees, inflation_rate_us,
  shareholder_equity <= 0 AS flag_negative_equity
FROM (
  SELECT *, UPPER(TRIM(company)) AS ticker_raw
  FROM `portodataanalyst.finance_analysis.financials`
);

#validasi
SELECT sektor, COUNT(*) n, STRING_AGG(DISTINCT company_name) tickers
FROM `portodataanalyst.finance_analysis.stg_financials`
GROUP BY sektor ORDER BY sektor;


--cek nama kolom
SELECT column_name, data_type
FROM `portodataanalyst.finance_analysis.INFORMATION_SCHEMA.COLUMNS`
WHERE table_name = 'stg_financials'
ORDER BY ordinal_position;


--Langkah 4.pemodelan (star schema ringan)
-- Dimensi perusahaan
CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.dim_company` AS
SELECT DISTINCT company_stock, company_name, sektor
FROM `portodataanalyst.finance_analysis.stg_financials`;

-- Dimensi makro (inflasi AS per tahun)
CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.dim_macro` AS
SELECT DISTINCT year, inflation_rate_us
FROM `portodataanalyst.finance_analysis.stg_financials`;

-- Tabel fakta
CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.fact_financials`
CLUSTER BY company_stock AS
SELECT * EXCEPT(company_name, sektor, inflation_rate_us)
FROM `portodataanalyst.finance_analysis.stg_financials`;

--validasi
SELECT 'dim_company' t, COUNT(*) n FROM `portodataanalyst.finance_analysis.dim_company`   
UNION ALL SELECT 'dim_macro', COUNT(*) FROM `portodataanalyst.finance_analysis.dim_macro` 
UNION ALL SELECT 'fact', COUNT(*) FROM `portodataanalyst.finance_analysis.fact_financials`; 


--Langkah 5. View matrix turunan
CREATE OR REPLACE VIEW `portodataanalyst.finance_analysis.v_metrics` AS
SELECT
  f.*,
  d.company_name, d.sektor, m.inflation_rate_us,
  SAFE_DIVIDE(gross_profit, revenue) * 100 AS gross_margin_pct,
  SAFE_DIVIDE(ebitda, revenue) * 100        AS ebitda_margin_pct,
  -- cash conversion hanya bermakna jika laba positif
  IF(net_income > 0, SAFE_DIVIDE(operating_cash_flow, net_income), NULL) AS cash_conversion,
  SAFE_DIVIDE(revenue * 1e6, number_of_employees) AS revenue_per_employee_usd,
  SAFE_DIVIDE(revenue - LAG(revenue) OVER w, ABS(LAG(revenue) OVER w)) * 100 AS revenue_yoy_pct,
  net_profit_margin - m.inflation_rate_us AS npm_minus_inflation
FROM `portodataanalyst.finance_analysis.fact_financials` f
JOIN `portodataanalyst.finance_analysis.dim_company` d USING (company_stock)
JOIN `portodataanalyst.finance_analysis.dim_macro`  m USING (year)
WINDOW w AS (PARTITION BY company_stock ORDER BY year);

--cek
SELECT company_stock, year, revenue, revenue_yoy_pct, cash_conversion, gross_margin_pct
FROM `portodataanalyst.finance_analysis.v_metrics`
WHERE company_stock = 'NVDA' ORDER BY year;


--ANALISIS
--Query 1. Profitabilitas per sektor
CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.rpt_sector_profitability` AS
SELECT
  sektor,
  COUNT(DISTINCT company_stock) AS n_companies,
  ROUND(AVG(net_profit_margin), 1) AS avg_npm,
  ROUND(APPROX_QUANTILES(net_profit_margin, 2)[OFFSET(1)], 1) AS median_npm,
  ROUND(STDDEV(net_profit_margin), 1) AS volatility_npm,
  ROUND(AVG(roa), 1) AS avg_roa
FROM `portodataanalyst.finance_analysis.v_metrics`
WHERE year BETWEEN 2009 AND 2022
  #AND company_stock <> 'SHLDQ'
GROUP BY sektor
ORDER BY avg_npm DESC;

--Query 2. Peringkat ROE per tahun
CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.ROE_pertahun` AS
SELECT year, company_name, ROUND(roe, 1) AS roe, ROUND(roa, 1) AS roa,
       RANK() OVER (PARTITION BY year ORDER BY roe DESC) AS roe_rank
FROM `portodataanalyst.finance_analysis.v_metrics`
WHERE year BETWEEN 2009 AND 2022
  AND flag_negative_equity = FALSE
QUALIFY roe_rank <= 3
ORDER BY year, roe_rank;

WITH top3 AS (
  SELECT year, company_name,
         RANK() OVER (PARTITION BY year ORDER BY roe DESC) AS r
  FROM `portodataanalyst.finance_analysis.v_metrics`
  WHERE year BETWEEN 2009 AND 2022 AND flag_negative_equity = FALSE
  QUALIFY r <= 3
)
SELECT company_name, COUNT(*) AS years_in_top3
FROM top3 GROUP BY company_name ORDER BY years_in_top3 DESC;

--Query 3. Studi kasus SHLDQ dan PCG
CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.SHLDQ_PCG_case` AS
WITH peers AS (
  SELECT year,
         APPROX_QUANTILES(net_profit_margin, 2)[OFFSET(1)] AS peer_median_npm,
         APPROX_QUANTILES(current_ratio, 2)[OFFSET(1)]      AS peer_median_cr
  FROM `portodataanalyst.finance_analysis.v_metrics`
  WHERE company_stock NOT IN ('SHLDQ','PCG')
  GROUP BY year
)
SELECT
  v.company_stock, v.year,
  ROUND(v.net_profit_margin, 1) AS npm,
  p.peer_median_npm,
  ROUND(v.current_ratio, 2) AS current_ratio,
  ROUND(p.peer_median_cr, 2) AS peer_median_cr,
  v.operating_cash_flow,
  v.shareholder_equity,
  ROUND(v.revenue_yoy_pct, 1) AS revenue_yoy_pct
FROM `portodataanalyst.finance_analysis.v_metrics` v
JOIN peers p USING (year)
WHERE v.company_stock IN ('SHLDQ','PCG')
ORDER BY v.company_stock, v.year;

--Uji ketepatan sinyal: apakah perusahaan lain juga punya tanda yang sama?
CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.warning_signals_v2` AS
SELECT
  company_stock, company_name, year,
  IF(net_income < 0, 1, 0)                                  AS sig_loss,
  IF(operating_cash_flow < 0, 1, 0)                         AS sig_neg_ocf,
  IF(revenue_yoy_pct < 0, 1, 0)                             AS sig_rev_decline,
  IF(shareholder_equity < 0 AND net_income < 0, 1, 0)       AS sig_neg_equity_distress,
  IF(net_income < 0, 1, 0) + IF(operating_cash_flow < 0, 1, 0)
    + IF(revenue_yoy_pct < 0, 1, 0)
    + IF(shareholder_equity < 0 AND net_income < 0, 1, 0)   AS n_signals
FROM `portodataanalyst.finance_analysis.v_metrics`
WHERE year BETWEEN 2009 AND 2022
  AND company_stock NOT IN ('BCS', 'AIG');   -- bank & asuransi dikecualikan


--Query 4. Kualitas laba (cash conversion)
CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.laba_cash_conevtional` AS
SELECT
  company_name,
  COUNT(cash_conversion) AS years_with_profit,
  ROUND(AVG(cash_conversion), 2) AS avg_cash_conversion,
  ROUND(APPROX_QUANTILES(cash_conversion, 2)[OFFSET(1)], 2) AS median_cash_conversion,
  COUNTIF(cash_conversion < 0.8) AS years_below_0_8
FROM `portodataanalyst.finance_analysis.v_metrics`
WHERE year BETWEEN 2009 AND 2022
GROUP BY company_name
ORDER BY median_cash_conversion;

--Query 5. Inflasi vs margin
CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.inflasi_vs_margin_company` AS
-- tempel query 1 di sini
SELECT
  company_name,
  COUNT(*) AS n_years,
  ROUND(CORR(inflation_rate_us, net_profit_margin), 2) AS corr_infl_npm,
  ROUND(CORR(inflation_rate_us, gross_margin_pct), 2)  AS corr_infl_gross_margin
FROM `portodataanalyst.finance_analysis.v_metrics`
WHERE year BETWEEN 2009 AND 2022
GROUP BY company_name
ORDER BY corr_infl_npm;

--Query 6. CAGR pendapatan
CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.CAGR_revenue` AS
WITH ends AS (
  SELECT
    company_name,
    MIN(year) AS first_year,
    MAX(year) AS last_year,
    ARRAY_AGG(revenue ORDER BY year ASC  LIMIT 1)[OFFSET(0)] AS rev_start,
    ARRAY_AGG(revenue ORDER BY year DESC LIMIT 1)[OFFSET(0)] AS rev_end
  FROM `portodataanalyst.finance_analysis.v_metrics`
  WHERE year BETWEEN 2009 AND 2022
  GROUP BY company_name
)
SELECT
  company_name, first_year, last_year,
  ROUND((POW(rev_end / rev_start, 1 / (last_year - first_year)) - 1) * 100, 1) AS revenue_cagr_pct
FROM ends
WHERE rev_start > 0 AND rev_end > 0
ORDER BY revenue_cagr_pct DESC;

--Query 7. Dekomposisi DuPont
CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.DuPont_dekomposisi` AS
SELECT
  company_name, year,
  ROUND(net_profit_margin, 1) AS npm_pct,
  ROUND(SAFE_DIVIDE(revenue, SAFE_DIVIDE(net_income, roa / 100)), 2) AS asset_turnover,
  ROUND(SAFE_DIVIDE(SAFE_DIVIDE(net_income, roa / 100), shareholder_equity), 2) AS equity_multiplier,
  ROUND(roe, 1) AS roe_reported
FROM `portodataanalyst.finance_analysis.v_metrics`
WHERE company_stock = 'AAPL'
  AND year BETWEEN 2009 AND 2022
ORDER BY year;

--validasi otomatis
CREATE OR REPLACE VIEW `portodataanalyst.finance_analysis.validation_results` AS
WITH checks AS (
  -- A. Jumlah baris di setiap layer (harus tidak ada baris hilang/berlipat)
  SELECT '01 rows raw' AS check_name, 161 AS expected,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.financials`) AS actual
  UNION ALL SELECT '02 rows stg', 161,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.stg_financials`)
  UNION ALL SELECT '03 rows fact', 161,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.fact_financials`)
  UNION ALL SELECT '04 rows v_metrics (deteksi fan-out join)', 161,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.v_metrics`)

  -- B. Grain dan kunci
  UNION ALL SELECT '05 distinct company-year di fact', 161,
         (SELECT COUNT(DISTINCT CONCAT(company_stock, '-', CAST(year AS STRING)))
          FROM `portodataanalyst.finance_analysis.fact_financials`)
  UNION ALL SELECT '06 dim_company rows', 12,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.dim_company`)
  UNION ALL SELECT '07 dim_company distinct company_stock', 12,
         (SELECT COUNT(DISTINCT company_stock) FROM `portodataanalyst.finance_analysis.dim_company`)
  UNION ALL SELECT '08 dim_macro rows (1 baris per tahun)', 15,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.dim_macro`)
  UNION ALL SELECT '09 jumlah sektor', 9,
         (SELECT COUNT(DISTINCT sektor) FROM `portodataanalyst.finance_analysis.dim_company`)
  UNION ALL SELECT '10 sektor NULL di dim_company', 0,
         (SELECT COUNTIF(sektor IS NULL) FROM `portodataanalyst.finance_analysis.dim_company`)

  -- C. Integritas referensi (fact tanpa pasangan di dimensi)
  UNION ALL SELECT '11 orphan fact -> dim_company', 0,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.fact_financials` f
          LEFT JOIN `portodataanalyst.finance_analysis.dim_company` d
            ON f.company_stock = d.company_stock
          WHERE d.company_stock IS NULL)
  UNION ALL SELECT '12 orphan fact -> dim_macro', 0,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.fact_financials` f
          LEFT JOIN `portodataanalyst.finance_analysis.dim_macro` m
            ON f.year = m.year
          WHERE m.year IS NULL)

  -- D. Rekonsiliasi nilai raw vs hasil akhir
  UNION ALL SELECT '13 total revenue raw = v_metrics',
         (SELECT ROUND(SUM(revenue), 1) FROM `portodataanalyst.finance_analysis.financials`),
         (SELECT ROUND(SUM(revenue), 1) FROM `portodataanalyst.finance_analysis.v_metrics`)
  UNION ALL SELECT '14 total net_income raw = v_metrics',
         (SELECT ROUND(SUM(net_income), 1) FROM `portodataanalyst.finance_analysis.financials`),
         (SELECT ROUND(SUM(net_income), 1) FROM `portodataanalyst.finance_analysis.v_metrics`)

  -- E. Kelengkapan dan rentang
  UNION ALL SELECT '15 min year', 2009,
         (SELECT MIN(year) FROM `portodataanalyst.finance_analysis.v_metrics`)
  UNION ALL SELECT '16 max year', 2023,
         (SELECT MAX(year) FROM `portodataanalyst.finance_analysis.v_metrics`)
  UNION ALL SELECT '17 NULL market_cap (PYPL 2014)', 1,
         (SELECT COUNTIF(market_cap_b_usd IS NULL) FROM `portodataanalyst.finance_analysis.v_metrics`)
  UNION ALL SELECT '18 flag_negative_equity = TRUE (MCD 7 + SHLDQ 4)', 11,
         (SELECT COUNTIF(flag_negative_equity) FROM `portodataanalyst.finance_analysis.v_metrics`)

  -- F. Metrik turunan
  UNION ALL SELECT '19 revenue_yoy_pct NULL (1 per perusahaan)', 12,
         (SELECT COUNTIF(revenue_yoy_pct IS NULL) FROM `portodataanalyst.finance_analysis.v_metrics`)
  UNION ALL SELECT '20 cash_conversion NULL = jumlah net_income <= 0',
         (SELECT COUNTIF(net_income <= 0) FROM `portodataanalyst.finance_analysis.v_metrics`),
         (SELECT COUNTIF(cash_conversion IS NULL) FROM `portodataanalyst.finance_analysis.v_metrics`)
  UNION ALL SELECT '21 npm tidak cocok hitung ulang (di luar BCS)', 0,
         (SELECT COUNTIF(ABS(net_profit_margin - SAFE_DIVIDE(net_income, revenue) * 100) > 1)
          FROM `portodataanalyst.finance_analysis.v_metrics`
          WHERE company_stock <> 'BCS')

  -- G. Tabel laporan
  UNION ALL SELECT '22 rpt_sector_profitability rows', 9,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.rpt_sector_profitability`)
  UNION ALL SELECT '23 CAGR_revenue rows', 12,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.CAGR_revenue`)
  UNION ALL SELECT '24 inflasi_vs_margin_company rows', 12,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.inflasi_vs_margin_company`)
  UNION ALL SELECT '25 SHLDQ_PCG_case rows (PCG 14 + SHLDQ 10)', 24,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.SHLDQ_PCG_case`)
  UNION ALL SELECT '26 DuPont_dekomposisi rows (AAPL 2009-2022)', 14,
         (SELECT COUNT(*) FROM `portodataanalyst.finance_analysis.DuPont_dekomposisi`)
)
SELECT check_name, expected, actual,
       IF(expected = actual, 'PASS', 'FAIL') AS status
FROM checks;

---membuat tabel log
CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.data_quality_log` AS
SELECT * FROM UNNEST(ARRAY<STRUCT<
  check_id INT64, check_name STRING, finding STRING,
  rows_affected INT64, impact STRING, decision STRING, status STRING>>[
 (1, '2a Cakupan panel', 'MSFT dan NVDA punya 2023; PYPL 2014-2022; SHLDQ 2009-2018', NULL,
     'Panel tidak seimbang, 2023 tidak representatif', 'Tren utama 2009-2022; periode dicantumkan di tabel', 'Ditandai'),
 (2, '2c NULL market cap', 'PYPL 2014 kosong', 1,
     'Bias kecil pada rata-rata market cap PYPL', 'Dibiarkan NULL, tidak diimputasi', 'Ditandai'),
 (3, '2f Label sektor', 'Kategori tidak konsisten dan beberapa label tidak sesuai bidang usaha', 52,
     'Group by sektor menyesatkan', 'Direlabel di staging: AIG Insurance, SHLDQ Retail, AMZN E-commerce, PCG Utilities', 'Diperbaiki'),
 (4, '2d Margin vs hitung ulang', 'Barclays: 5 baris selisih lebih dari 1 poin', 5,
     'Margin BCS tidak persis konsisten', 'Dibiarkan, ditandai', 'Ditandai'),
 (5, '2e Ekuitas negatif', 'MCD 7 baris, SHLDQ 4 baris', 11,
     'ROE dan D/E tidak bermakna', 'Kolom flag_negative_equity; dikeluarkan dari analisis ROE', 'Ditandai'),
 (6, '2g Outlier ROE', 'Apple 2021-2022 (150,1 dan 197,0)', 2,
     'Menarik rata-rata ROE', 'Valid; dijelaskan lewat DuPont (leverage)', 'Dibiarkan'),
 (7, 'Filter SHLDQ di Query 1', 'Retail hanya berisi Amazon karena SHLDQ difilter', 10,
     'n_companies dan angka sektor menyesatkan', 'Sektor dipisah: Retail dan E-commerce, filter dihapus', 'Diperbaiki'),
 (8, 'Rekonsiliasi ROE', 'ROE tidak cocok dengan NI / ekuitas di AIG (3), BCS (2), SHLDQ (2)', 7,
     'Peringkat ROE AIG 2010 keliru', 'BCS dan AIG dikeluarkan dari peringkat ROE; Query 2 diulang', 'Diperbaiki'),
 (9, 'Gross profit Barclays', 'gross_profit sama dengan revenue (gross margin 100%)', 14,
     'Korelasi gross margin BCS = NaN', 'BCS dikeluarkan dari analisis gross margin', 'Ditandai'),
 (10, 'revenue_yoy NULL', 'Tahun pertama tiap perusahaan tidak punya pembanding', 12,
     'Sinyal pendapatan turun tidak dihitung di tahun pertama', 'Dibiarkan', 'OK'),
 (11, 'Cash conversion Sears', 'Hanya 3 tahun laba positif (margin 0,1-0,5%)', 3,
     'Rasio 8,68 tidak bermakna', 'Dilaporkan, tidak dijadikan kesimpulan', 'Ditandai'),
 (12, 'Korelasi inflasi', 'Hubungan didominasi lonjakan 2021-2022 dan tren waktu', NULL,
     'Korelasi tampak lebih kuat dari kenyataan', 'Dilaporkan dengan uji tanpa 2021-2022', 'Ditandai'),
 (13, 'Sinyal peringatan PG&E', 'PG&E 2019 hanya 1 sinyal', 1,
     'Kerangka tidak mendeteksi kasus ini', 'Dilaporkan sebagai keterbatasan', 'Ditandai'),
 (14, 'Ekuitas tipis MCD 2015', 'Ekuitas masih positif tetapi sangat kecil, ROE 63,9', 1,
     'Flag negatif tidak menangkapnya', 'ROE dibaca bersama ROA dan D/E', 'Ditandai'),
 (15, 'Definisi tahun fiskal', 'year = tahun kalender saat tahun fiskal berakhir', NULL,
     'Pergeseran vs inflasi kalender; narasi Sears',
     'Terkonfirmasi: Apple 24 Sep 2022, MSFT 30 Jun 2022, AMZN 31 Des 2022, NVDA 30 Jan 2022, SHLDQ 28 Jan 2012 dan 3 Feb 2018', 'Terkonfirmasi'),
 (16, 'Spot check ke laporan resmi', 'Apple, Microsoft, Amazon, NVIDIA cocok; Sears 2012, 2017, 2018 cocok semua; Barclays 2022 cocok setelah konversi kurs 1,2369', 6,
     'Dataset akurat terhadap sumber resmi pada sampel yang diperiksa', 'Tidak ada koreksi diperlukan', 'OK'),
 (17, 'Mata uang Barclays', 'Laporan 20-F dalam GBP; dataset dalam USD dengan kurs tunggal 1,2369 (termasuk ekuitas)', 14,
     'Perbedaan kecil vs kurs akhir tahun untuk ekuitas', 'Dicatat di README', 'Ditandai'),
 (18, 'Definisi net income Barclays', 'Dataset memakai laba untuk pemegang saham biasa (GBP 5.023 juta di 2022), bukan profit after tax (GBP 5.973 juta)', 14,
     'Margin BCS tidak persis konsisten dengan metrik lain', 'Hanya 2022 diverifikasi; tahun lain dugaan', 'Ditandai'),
 (19, 'Label tahun Sears', 'Baris 2018 = tahun fiskal berakhir 3 Feb 2018, sebelum kebangkrutan Oktober 2018', 10,
     'Narasi tahun kebangkrutan bisa keliru', 'Narasi diubah menjadi 10-K terakhir sebelum kebangkrutan', 'Diperbaiki')
]);

---view khusus dashboard
CREATE OR REPLACE VIEW `portodataanalyst.finance_analysis.dash_metrics` AS
SELECT
  company_stock, company_name, sektor, year,
  DATE(year, 12, 31) AS year_date,
  year BETWEEN 2009 AND 2022 AS in_core_period,
  company_stock IN ('BCS','AIG') AS is_financial,
  revenue, gross_profit, net_income, ebitda, shareholder_equity,
  operating_cash_flow, current_ratio, number_of_employees, market_cap_b_usd,
  net_profit_margin, gross_margin_pct, ebitda_margin_pct, roa,
  net_profit_margin / 100 AS npm_pct,
  roa / 100              AS roa_pct,
  revenue_yoy_pct, inflation_rate_us,
  IF(flag_negative_equity OR company_stock IN ('BCS','AIG'), NULL, roe)               AS roe_valid,
  IF(flag_negative_equity OR company_stock IN ('BCS','AIG'), NULL, roe / 100)         AS roe_pct,
  IF(flag_negative_equity OR company_stock IN ('BCS','AIG'), NULL, debt_equity_ratio) AS de_valid,
  IF(company_stock IN ('BCS','AIG'), NULL, cash_conversion)                           AS cash_conversion_valid,
  IF(company_stock IN ('BCS','AIG'), NULL, ebitda_margin_pct / 100)                   AS ebitda_pct_valid,
  IF(company_stock IN ('BCS','AIG'), NULL, current_ratio)                             AS current_ratio_valid,
  revenue_yoy_pct / 100                                                               AS yoy_pct,
  IF(company_stock IN ('BCS','AIG'), NULL, gross_margin_pct / 100)               AS gross_margin_valid_pct,
  IF(company_stock IN ('BCS','AIG'), NULL, SAFE_DIVIDE(revenue * 1000, number_of_employees)) AS rev_per_employee_k,
  SAFE_DIVIDE(revenue, FIRST_VALUE(revenue) OVER (PARTITION BY company_stock ORDER BY year)) * 100 AS revenue_index
FROM `portodataanalyst.finance_analysis.v_metrics`;


CREATE OR REPLACE TABLE `portodataanalyst.finance_analysis.spot_check_log` AS
SELECT * FROM UNNEST(ARRAY<STRUCT<
  company STRING, fiscal_year_end STRING, dataset_year INT64,
  revenue FLOAT64, net_income FLOAT64, equity FLOAT64,
  source_document STRING, result STRING, note STRING>>[
 ('Apple',          '2022-09-24', 2022, 394328, 99803,  50672,  'Form 10-K FY2022', 'Matched', ''),
 ('Microsoft',      '2022-06-30', 2022, 198270, 72738,  166542, 'Form 10-K FY2022', 'Matched', ''),
 ('Amazon',         '2022-12-31', 2022, 513983, -2722,  146043, 'Form 10-K FY2022', 'Matched', ''),
 ('NVIDIA',         '2022-01-30', 2022, 26914,  9752,   26612,  'Form 10-K FY2022', 'Matched', 'Fiscal year ends Jan 2022'),
 ('Sears Holdings', '2012-01-28', 2012, 41567,  -3140,  4341,   'Form 10-K FY2011', 'Matched', 'Revenue line is Merchandise sales and services; dataset 2012 = Sears fiscal 2011'),
 ('Barclays',       '2022-12-31', 2022, 30868,  6213,   85668,  'Form 20-F FY2023 (2022 comparatives)', 'Matched after conversion', 'GBP 24,956m / 5,023m / 69,260m x 1.2369; net income = profit attributable to ordinary equity holders'),
 ('Alphabet',       '2022-12-31', 2022, 282836, 59972,  256144, 'Form 10-K FY2022', 'Matched', 'Fiscal year end Des 2022'),
 ('Intel',          '2022-12-31', 2022, 63054,  8017,   103286, 'Form 10-K FY2022', 'Matched', 'Fiscal year end Des 2022'),
 ('PayPal',         '2022-12-31', 2022, 27518,  2419,   20274,  'Form 10-K FY2022', 'Matched', 'Fiscal year end Des 2022'),
 ('AIG',            '2022-12-31', 2022, 56437,  10247,  42235,  'Form 10-K FY2022', 'Matched', 'Fiscal year end Des 2022'),
 ("McDonald's",     '2022-12-31', 2022, 23182.6, 6177.4, -6003.4, 'Form 10-K FY2022', 'Matched', 'Negative equity'),
 ('PG&E',           '2022-12-31', 2022, 21680,  1800,   23075,  'Form 10-K FY2022', 'Matched', 'Net Income (Loss)')
]);