# =============================================================================
# ANALYSIS
#
# Input : data/processed/orders_clean.csv  (from R/01_data_prep.R)
# Output: output/bootstrap_ci.csv,
#         output/secondary_duration_table.csv, output/sensitivity.csv,
#         output/regressions.txt
# =============================================================================

suppressPackageStartupMessages({
  library(data.table)
  library(fixest)
})

B <- as.integer(Sys.getenv("N_BOOT", "1000"))  # bootstrap replications (reps = 1000, as in Week 10)
dir.create("output", showWarnings = FALSE)

d <- fread("data/processed/orders_clean.csv")
d[, workload_grp := factor(workload_grp, levels = c("1", "2", "3", "4+"))]   # CSV stores it as text
d <- d[in_sample == TRUE]
d[, courier_id := as.integer(courier_id)]
d[, late_pp := 100 * late]                     # 0 / 100 -> coefficients in percentage points
cat("Analysis sample:", nrow(d), "orders,", uniqueN(d$courier_id), "couriers\n")

# =============================================================
# 1. Regressions (reference group: workload = 1, courier carries only this order)
#    Controls: straight-line distance; FE for delivery area and day x hour of
#    acceptance; courier FE. SEs clustered by courier.
#  =============================================================
rhs_raw  <- "i(workload_grp, ref = '1')"
rhs_ctrl <- "i(workload_grp, ref = '1') + distance_km | da_id + day^hour"
rhs_main <- "i(workload_grp, ref = '1') + distance_km | da_id + day^hour + courier_id"
fml <- function(y, rhs) as.formula(paste(y, "~", rhs))

fit <- function(y, rhs, data) feols(fml(y, rhs), data = data, cluster = ~courier_id)
models <- list(
  "(1) No controls"                  = fit("late_pp", rhs_raw,  d),
  "(2) + Distance, area, day-hour"   = fit("late_pp", rhs_ctrl, d),
  "(3) + Courier FE"                 = fit("late_pp", rhs_main, d),
  "(4) Off-peak"                     = fit("late_pp", rhs_main, d[peak == 0]),
  "(5) Peak"                         = fit("late_pp", rhs_main, d[peak == 1]))

dur_models <- list(
  "(1) No controls"  = fit("duration_min", rhs_raw,  d),
  "(3) + Courier FE" = fit("duration_min", rhs_main, d),
  "(4) Off-peak"     = fit("duration_min", rhs_main, d[peak == 0]),
  "(5) Peak"         = fit("duration_min", rhs_main, d[peak == 1]))

# Sensitivity checks for the headline column (3)
sens_models <- list(
  "headline"                       = models[["(3) + Courier FE"]],
  "drop extreme (dur>180, km>15)"  = fit("late_pp", rhs_main, d[extreme == FALSE]),
  "+ promised window control"      = fit("late_pp", sub("distance_km", "distance_km + promised_min", rhs_main), d),
  "+ restaurant FE"                = fit("late_pp", paste(rhs_main, "+ poi_id"), d))

sink("output/regressions.txt")
cat("=== Headline: late delivery (percentage points) ===\n")
print(etable(models, digits = 3, se.below = TRUE))
cat("\n=== Secondary: delivery duration (minutes) ===\n")
print(etable(dur_models, digits = 3, se.below = TRUE))
cat("\n=== Sensitivity of column (3) ===\n")
print(etable(sens_models, digits = 3, se.below = TRUE))
sink()
cat(readLines("output/regressions.txt"), sep = "\n")

tidy <- function(ms) rbindlist(lapply(names(ms), function(nm) {
  ct <- coeftable(ms[[nm]])
  data.table(model = nm, term = rownames(ct), estimate = ct[, 1], se = ct[, 2], nobs = nobs(ms[[nm]]))
}))
fwrite(tidy(dur_models),  "output/secondary_duration_table.csv")
fwrite(tidy(sens_models), "output/sensitivity.csv")

#  =============================================================
# 2. Bootstrap 95% confidence intervals for columns (3)-(5) and the peak gap
#    Two adaptations to our data:
#      - The statistic is a regression coefficient, not a mean, so each
#        resample re-runs the regression.
#      - We resample COURIERS, not single orders (a cluster bootstrap). A
#        courier delivers ~110 orders, and orders of the same courier are not
#        independent draws. Resampling orders one by one would pretend we had
#        546k independent observations and make the intervals too narrow.
#        A courier drawn twice gets a new id for each copy, so each copy has its
#        own courier fixed effect.
#  =============================================================
wl_terms <- c("workload_grp::2", "workload_grp::3", "workload_grp::4+")
f_main <- fml("late_pp", rhs_main)
rows_by_courier <- split(seq_len(nrow(d)), d$courier_id)
nC <- length(rows_by_courier)

coefs_3 <- function(data) {
  b_all  <- coef(feols(f_main, data = data,            notes = FALSE, warn = FALSE))[wl_terms]
  b_off  <- coef(feols(f_main, data = data[peak == 0], notes = FALSE, warn = FALSE))[wl_terms]
  b_peak <- coef(feols(f_main, data = data[peak == 1], notes = FALSE, warn = FALSE))[wl_terms]
  c(setNames(b_all,  paste0("all:",     wl_terms)),
    setNames(b_off,  paste0("offpeak:", wl_terms)),
    setNames(b_peak, paste0("peak:",    wl_terms)),
    setNames(b_peak - b_off, paste0("gap_peak_minus_offpeak:", wl_terms)))
}

boot_once <- function() {
  s    <- sample.int(nC, nC, replace = TRUE)
  idx  <- rows_by_courier[s]
  bd   <- d[unlist(idx, use.names = FALSE)]
  bd[, courier_id := rep.int(seq_along(s), lengths(idx))]
  coefs_3(bd)
}

cat("\nRunning", B, "courier-cluster bootstrap replications...\n")
set.seed(1)   # the same random draws every time (as in the Week 10 script)
t0 <- Sys.time()
boot <- do.call(rbind, lapply(seq_len(B), function(b) {
  if (b %% 25 == 0) cat("  rep", b, "\n")
  boot_once()
}))
cat("Bootstrap time:", round(difftime(Sys.time(), t0, units = "mins"), 1), "min\n")

point <- coefs_3(d)
ci <- data.table(term = names(point), estimate = point,
                 ci_low  = apply(boot, 2, quantile, 0.025),
                 ci_high = apply(boot, 2, quantile, 0.975),
                 boot_se = apply(boot, 2, sd), B = B)
fwrite(ci, "output/bootstrap_ci.csv")
print(ci)