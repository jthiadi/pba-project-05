# pba-project-05

## Milestone 4: First analysis

**Research question:** How does multi-order courier workload relate to delivery lateness and courier productivity, and how do these relationships differ between peak and off-peak periods?

In Milestone 3, Figure 2 showed that late-delivery rates go up as couriers carry more orders, and more steeply off-peak than at peak. For this milestone we put numbers on that pattern. We regress late delivery on the courier's workload when the order was accepted, add controls one step at a time, and then run the same model separately for off-peak and peak orders. Late delivery is coded 0/100, so the coefficients are in percentage points.

Main result: if we compare orders handled by the same courier, in the same delivery area and hour, over the same distance, an order accepted while the courier already had three or more unfinished orders is 8.5 percentage points more likely to arrive late than an order the courier carried alone (95% bootstrap CI 8.0 to 9.0). For comparison, 11.3% of single orders are late. The gap is 12.2 points off-peak and 6.6 points at peak. These are associations, not causal effects.

The headline table is [output/headline_table.csv](output/headline_table.csv).

## What's in this folder

- `R/01_data_prep.R` cleans the raw data and builds the variables: workload at acceptance, late delivery, delivery duration, distance and the peak flag.
- `R/02_analysis.R` runs the regressions, the robustness checks and the bootstrap.
- `R/03_headline_table.R` builds Table 1 from the regressions and the saved bootstrap results.
- `output/` holds the results:
  - [headline_table.csv](output/headline_table.csv): Table 1.
  - [bootstrap_ci.csv](output/bootstrap_ci.csv): the 95% confidence intervals.
  - [regressions.txt](output/regressions.txt): the full regression output with clustered standard errors.
  - [secondary_duration_table.csv](output/secondary_duration_table.csv): the same model with delivery time in minutes as the outcome.
  - [sensitivity.csv](output/sensitivity.csv): the robustness checks.
  - [analysis_log.txt](output/analysis_log.txt): the console log of the last full run.

## Reproduce from the Milestone 4 folder

```r
# Install once in R if needed:
install.packages(c("data.table", "fixest"))
```

```sh
# Downloads the raw files from the Meituan repository if they are not in data/raw/ yet,
# then writes data/processed/orders_clean.csv (about 110 MB). Internet needed once.
Rscript R/01_data_prep.R

# Regressions and the bootstrap. The 1,000 bootstrap rounds took about 55 minutes on our laptop.
Rscript R/02_analysis.R

# Rebuilds Table 1 in a few seconds from the saved bootstrap results.
Rscript R/03_headline_table.R
```

Run the scripts with the working directory set to the Milestone 4 folder. For a quick test, set `N_BOOT=50` before running `02_analysis.R`, but note that this overwrites `output/bootstrap_ci.csv`. The first script expects the waybill file as the original ZIP (`all_waybill_info_meituan_0322.csv.zip`) and downloads it if it is missing.

## Definitions

The sample and the workload definition are the same as in Milestone 3; see the [Milestone 3 codebook](../Milestone%203/data/CODEBOOK.md). The sample is 546,364 completed, non-pre-booked orders from 4,890 couriers. Workload counts the orders a courier had accepted but not yet delivered at the moment of acceptance, including the new order and any pre-booked deliveries. Peak means acceptance between 11:00-14:00 or 17:00-20:00 China time (UTC+8).

New in this milestone:

- **Distance** is the straight-line distance from restaurant to customer, in km.
- **Controls** are fixed effects for the 23 delivery areas, each day-by-hour of acceptance, and each courier.
- **Confidence intervals** come from a bootstrap with 1,000 rounds and `set.seed(1)`. Each round resamples couriers and keeps all of a courier's orders together, because orders from the same courier are not independent. We use the percentile method from class.

`data/raw/` and `data/processed/` stay on our computers and are not committed. The raw files are large, and the source terms do not allow us to share them.

## Data attribution

This research was supported by data provided by Meituan.

Source: [Meituan INFORMS TSL Research Challenge](https://github.com/meituan/Meituan-INFORMS-TSL-Research-Challenge). The source data terms state CC BY-NC 4.0 and restrict redistribution of the dataset. These terms apply separately from the MIT license of this repository.

## Team

Grace Angeline Sun 114006473; Jennifer Nathania 112006202; Justin Thiadi 112006234; Mario Ananda Salim 112006261; Steven Indrawan 112006211.
