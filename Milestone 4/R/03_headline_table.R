# =============================================================================
# HEADLINE TABLE
#
# Refits the five regressions of R/02_analysis.R (a few seconds) and combines
# them with the saved bootstrap confidence intervals, so the table can be
# changed without re-running the 1,000-rep bootstrap.
#
# Input : data/processed/orders_clean.csv, output/bootstrap_ci.csv
# Output: output/headline_table.csv
# =============================================================================

suppressPackageStartupMessages({
  library(data.table)
  library(fixest)
})

d <- fread("data/processed/orders_clean.csv")
d[, workload_grp := factor(workload_grp, levels = c("1", "2", "3", "4+"))]   # CSV stores it as text
d <- d[in_sample == TRUE]
d[, courier_id := as.integer(courier_id)]
d[, late_pp := 100 * late]

ci <- fread("output/bootstrap_ci.csv")

# Same specifications as R/02_analysis.R
rhs_raw  <- "i(workload_grp, ref = '1')"
rhs_ctrl <- "i(workload_grp, ref = '1') + distance_km | da_id + day^hour"
rhs_main <- "i(workload_grp, ref = '1') + distance_km | da_id + day^hour + courier_id"
fit <- function(rhs, data) feols(as.formula(paste("late_pp ~", rhs)), data = data,
                                 cluster = ~courier_id, notes = FALSE)

samples <- list(d, d, d, d[peak == 0], d[peak == 1])
# Column names exactly as in the submitted Table 1
models <- list(
  "(1) No Controls (%)"                 = fit(rhs_raw,  samples[[1]]),
  "(2) + Distance, area, day-hour (%)"  = fit(rhs_ctrl, samples[[2]]),
  "(3) + Courier controls (%)"          = fit(rhs_main, samples[[3]]),
  "(4) Off-Peak Period (%) [95 CI]"     = fit(rhs_main, samples[[4]]),
  "(5) Peak Period (%) [95 CI]"         = fit(rhs_main, samples[[5]]))

# Check that the refit matches the estimates the bootstrap was centred on
stopifnot(isTRUE(all.equal(unname(coef(models[[3]])["workload_grp::4+"]),
                           ci[term == "all:workload_grp::4+", estimate])))

# === COEF ROWS === 
fmt <- function(x, k = 2) formatC(x, format = "f", digits = k, big.mark = ",")
wl_terms <- c("workload_grp::2", "workload_grp::3", "workload_grp::4+")
row_labels <- c("workload_grp::2"  = "2 orders",
                "workload_grp::3"  = "3 orders",
                "workload_grp::4+" = "≥4 orders",
                "distance_km"      = "Distance (km)")
ci_cols <- setNames(c("all:", "offpeak:", "peak:"), names(models)[3:5])

tab <- data.table(term = names(row_labels), Variable = unname(row_labels))
for (nm in names(models)) {
  b <- coef(models[[nm]])
  tab[, (nm) := sapply(term, function(t) {
    if (!t %in% names(b)) return("-")
    out <- fmt(b[t])
    if (nm %in% names(ci_cols) && t %in% wl_terms) {
      r <- ci[term == paste0(ci_cols[[nm]], t)]
      out <- paste0(out, " [", fmt(r$ci_low), ", ", fmt(r$ci_high), "]")
    }
    out
  })]
}
tab[, term := NULL]

# BOTTOM ROWS
used <- function(k) samples[[k]][obs(models[[k]])]
ref_rate <- function(x) fmt(100 * mean(x[workload_grp == "1", late]), 1)
extra <- rbind(
  c("Baseline late rate", sapply(seq_along(models), function(k) ref_rate(used(k)))),
  c("Orders",    sapply(models, function(m) fmt(nobs(m), 0))),
  c("Couriers",  sapply(seq_along(models), function(k) fmt(uniqueN(used(k)$courier_id), 0))),
  c("R-squared", sapply(models, function(m) fmt(r2(m, "r2"), 3))))
extra <- as.data.table(extra); setnames(extra, names(tab))
tab <- rbind(tab, extra)

fwrite(tab, "output/headline_table.csv", bom = TRUE)   # BOM so Excel shows the ≥ sign
print(tab)
cat("
Wrote output/headline_table.csv (bootstrap B =", ci$B[1], ")
")
