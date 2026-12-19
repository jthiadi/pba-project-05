# =============================================================================
# 06_peak.R  (Phase 5: peak vs off-peak, and bootstrap confidence intervals)
# 1. Runs the headline model (column 3 of 05_models.R) separately for off-peak
#    and peak orders. Peak = 10:45-13:00 and 17:00-19:00 (Meituan's data paper).
# 2. Tests the peak - off-peak difference formally with ONE fully interacted model
#    (every coefficient and fixed effect allowed to differ by period), so its
#    interaction terms equal the split-sample differences, with clustered SEs.
# 3. Courier-cluster bootstrap (as in Milestone 4): resample couriers with
#    replacement, keep each courier's orders together, re-run the models, and take
#    the 2.5th and 97.5th percentiles. set.seed(1), percentile method.
# Outputs:
#   output/tables/peak_coefs.csv        split-sample and interaction coefficients (clustered SEs)
#   output/tables/peak_test.csv         joint test that the three peak differences are zero
#   output/tables/bootstrap_ci.csv      bootstrap 95% CIs (all / off-peak / peak / gap)
#   output/tables/bootstrap_draws.csv   every bootstrap draw (for checks and figures)
#   output/logs/06_peak.txt             full log
# Run from the project root:  Rscript R/06_peak.R
# The bootstrap takes about an hour for 1,000 reps. For a quick test, set the
# environment variable N_BOOT (e.g. N_BOOT=20); results then go to *_test.csv files.
# =============================================================================

suppressPackageStartupMessages({library(data.table); library(fixest)})
dir.create("output/tables", showWarnings = FALSE, recursive = TRUE)
dir.create("output/logs",   showWarnings = FALSE, recursive = TRUE)
B <- as.integer(Sys.getenv("N_BOOT", "1000"))
suffix <- if (B < 1000) "_test" else ""      # never overwrite the full results with a test run
sink(paste0("output/logs/06_peak", suffix, ".txt"), split = TRUE)

d <- readRDS("data/processed/orders_clean.rds")[in_sample == TRUE]
d[, late_pp := 100 * late]
setkey(d, courier_id)

wl_terms <- c("workload_grp::2", "workload_grp::3", "workload_grp::4+")
f_main <- late_pp ~ i(workload_grp, ref = "1") + distance_km | da_id + day_hour + courier_id

# --- 1. Split-sample models -----------------------------------------------------------
m_off  <- feols(f_main, d[peak == 0], cluster = ~courier_id)
m_peak <- feols(f_main, d[peak == 1], cluster = ~courier_id)

# --- 2. Fully interacted model: formal test of the difference --------------------------
# Off-peak coefficients are the base; the ":peak" terms are peak minus off-peak.
# Area and courier fixed effects are allowed to differ by period (da_id^peak,
# courier_id^peak), and so are day x hour cells, because the 10:00 hour is split
# at 10:45 by the peak definition.
m_int <- feols(late_pp ~ i(workload_grp, ref = "1") + i(workload_grp, peak, ref = "1") +
                 distance_km + distance_km:peak | da_id^peak + day_hour^peak + courier_id^peak,
               d, cluster = ~courier_id)
etable(m_off, m_peak, m_int, headers = c("Off-peak", "Peak", "Interacted"), digits = 3)

gap_terms <- grep("workload_grp::.*:peak", names(coef(m_int)), value = TRUE)
cat("\nCheck: interaction terms equal peak minus off-peak split coefficients:\n")
print(cbind(interaction = coef(m_int)[gap_terms], split_diff = coef(m_peak)[wl_terms] - coef(m_off)[wl_terms]))

wt <- wald(m_int, keep = "workload_grp::.*:peak", print = FALSE)
cat(sprintf("\nJoint test that all three peak differences are zero: F = %.1f, p = %.2g\n", wt$stat, wt$p))
fwrite(data.table(test = "workload x peak = 0 (3 terms)", F = wt$stat, df1 = wt$df1, df2 = wt$df2, p = wt$p),
       paste0("output/tables/peak_test", suffix, ".csv"))

tidy <- function(m, label, keep) {
  ct <- coeftable(m)[keep, , drop = FALSE]
  data.table(model = label, term = sub("workload_grp::", "workload_", rownames(ct)),
             estimate = ct[, 1], se = ct[, 2], p = ct[, 4], n_orders = nobs(m))
}
peak_coefs <- rbind(tidy(m_off, "Off-peak", c(wl_terms, "distance_km")),
                    tidy(m_peak, "Peak", c(wl_terms, "distance_km")),
                    tidy(m_int, "Peak minus off-peak", gap_terms))
peak_coefs[, term := sub(":peak$", "", term)]
baseline <- d[workload_grp == "1", .(baseline_late = 100 * mean(late)), by = .(model = fifelse(peak == 1, "Peak", "Off-peak"))]
peak_coefs <- merge(peak_coefs, baseline, by = "model", all.x = TRUE, sort = FALSE)
fwrite(peak_coefs, paste0("output/tables/peak_coefs", suffix, ".csv"))

# --- 3. Courier-cluster bootstrap ------------------------------------------------------
# Each draw re-runs: the pooled headline model, the off-peak model and the peak model.
coefs_3 <- function(data) {
  b_all  <- coef(feols(f_main, data = data,            notes = FALSE, warn = FALSE))[wl_terms]
  b_off  <- coef(feols(f_main, data = data[peak == 0], notes = FALSE, warn = FALSE))[wl_terms]
  b_peak <- coef(feols(f_main, data = data[peak == 1], notes = FALSE, warn = FALSE))[wl_terms]
  c(setNames(b_all,         paste0("all:",     wl_terms)),
    setNames(b_off,         paste0("offpeak:", wl_terms)),
    setNames(b_peak,        paste0("peak:",    wl_terms)),
    setNames(b_peak - b_off, paste0("gap:",    wl_terms)))
}

rows_by_courier <- split(seq_len(nrow(d)), d$courier_id)
nC <- length(rows_by_courier)
boot_once <- function() {
  s   <- sample.int(nC, nC, replace = TRUE)
  idx <- rows_by_courier[s]
  bd  <- d[unlist(idx, use.names = FALSE)]
  bd[, courier_id := rep.int(seq_along(s), lengths(idx))]   # a courier drawn twice = two couriers
  coefs_3(bd)
}

cat("\nRunning", B, "courier-cluster bootstrap replications...\n")
set.seed(1)
t0 <- Sys.time()
boot <- do.call(rbind, lapply(seq_len(B), function(b) {
  if (b %% 50 == 0) cat("  rep", b, "-", round(difftime(Sys.time(), t0, units = "mins"), 1), "min\n")
  boot_once()
}))
cat("Bootstrap time:", round(difftime(Sys.time(), t0, units = "mins"), 1), "min\n")
fwrite(as.data.table(boot), paste0("output/tables/bootstrap_draws", suffix, ".csv"))

point <- coefs_3(d)
ci <- data.table(term = sub("workload_grp::", "workload_", names(point)), estimate = point,
                 ci_low  = apply(boot, 2, quantile, 0.025),
                 ci_high = apply(boot, 2, quantile, 0.975),
                 boot_se = apply(boot, 2, sd), B = B)
fwrite(ci, paste0("output/tables/bootstrap_ci", suffix, ".csv"))
print(ci, digits = 3)
sink()
