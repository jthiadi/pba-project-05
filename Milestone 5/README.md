# One More Order: The Causal Effect of Order Bundling on Courier Time and Customer Waiting, Using Meituan Data

PBA course project, Group 5 (Grace Angeline Sun, Jennifer Nathania, Justin Thiadi, Mario Ananda Salim, Steven Indrawan).

**Research question.** When a Meituan courier carries several orders at once, how many courier minutes does bundling save per order, how many extra minutes of waiting does it add for each customer, and how does this exchange rate differ between peak and off-peak hours?

The article is `article/index.qmd` (rendered: `article/index.html`).

**Interactive page:** `web/index.html`, "One more order?". Pick peak or off-peak and how many orders a courier carries at once, and see the courier minutes saved, the extra customer wait and the exchange rate, then set your own value of a courier minute to see which bundle sizes are worth making. Download or clone the folder and open the file in a browser; it needs no server or internet connection, and `web/data.js` must sit next to it.

## Data

The raw data is **not stored in this repository**. It is Meituan's public dataset for the 2025 INFORMS TSL Data-Driven Research Challenge:

- Source: <https://github.com/meituan/Meituan-INFORMS-TSL-Research-Challenge>
- Period: October 17–24, 2022, one anonymized city in China (568,546 orders, 4,955 couriers)
- Licence: CC BY-NC 4.0, which restricts redistribution, so we download the files rather than commit them
- Files used: `all_waybill_info_meituan_0322.csv` (orders; published as a 39 MB zip, 122 MB unzipped), `courier_wave_info_meituan.csv` (courier delivery waves), `dispatch_rider_meituan.csv` (dispatch snapshots, used only to check our workload measure)

`R/01_download.R` downloads these files into `data/raw/` from a **pinned commit** of Meituan's repository and checks each file's MD5 checksum, so everyone analyses exactly the same data. Processed files are rebuilt by the scripts and are not committed either.

Variable definitions: `codebook.md`.

## How to reproduce

Requires R (tested with 4.6.1) and Quarto. Run from the project root, in order:

| Script | What it does | Main outputs |
|---|---|---|
| `R/00_setup.R` | Installs missing R packages, prints versions | — |
| `R/01_download.R` | Downloads the raw data, checks checksums | `data/raw/` |
| `R/02_load_inspect.R` | Checks the raw files before cleaning | `output/tables/raw_*.csv` |
| `R/03_clean.R` | Builds the analysis sample, workload, bundles and outcomes; checks measures against Meituan's records | `data/processed/orders_clean.rds` |
| `R/04_descriptives.R` | Model-free figures and tables | `fig_workload_by_hour`, `fig_delay_distribution`, `fig_late_by_workload`, `fig_bundle_raw` |
| `R/05_models.R` | Workload-at-acceptance regressions (earlier milestones) | `main_coefs.csv` |
| `R/06_peak.R` | Workload: peak vs off-peak, courier bootstrap (about 1 hour) | `bootstrap_ci.csv` |
| `R/07_main_figure.R` | Workload figure | `fig_main_effects` |
| `R/08_robustness.R` | Workload robustness checks | `robust_*.csv` |
| `R/09_bundling.R` | **Main causal analysis**: courier minutes saved, extra customer wait, exchange rate; courier bootstrap (about 1 hour) | `exchange_rate.csv`, `exchange_by_size.csv` |
| `R/10_exchange_figure.R` | Main figure | `fig_exchange_rate` |
| `R/11_bundle_robustness.R` | Headline staged table, peak vs off-peak hypothesis tests, robustness of the exchange rate (run after 09) | `bundle_headline.csv`, `bundle_tests.csv`, `robust_exchange.csv` |
| `R/12_bundle_size_held.R` | Repeats the by-size results with bundle size = orders carried **at once** (a chain A-B-C can have at most 2 at once); same estimator, overall averages unchanged | `exchange_by_held.csv`, `held_vs_chain.csv`, `fig_bundle_size_held` |
| `R/13_web_data.R` | Exports the estimates the interactive page shows (run after 09, 11 and 12) | `web/data.js` |

`R/bundle_functions.R` holds the estimator shared by scripts 09 and 11; `R/theme.R` holds the figure style.

Then render the article:

```
quarto render article/index.qmd
```

For a quick test of the bootstrap scripts, set `N_BOOT=20` (results go to `*_test` files and never overwrite the full results).

## Data attribution

This research was supported by data provided by Meituan.
