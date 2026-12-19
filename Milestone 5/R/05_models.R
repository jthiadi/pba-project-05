# =============================================================================
# 05_models.R  (Phase 4: main regression)
# Linear probability model of late delivery on courier workload at acceptance,
# adding controls in stages:
#   (1) no controls
#   (2) + delivery distance, delivery-area FE, day x hour FE
#   (3) + courier FE                                   <- headline model
#   (4) + pickup distance and expected prep time       (new controls)
# Outcome is late x 100, so coefficients are percentage points.
# Standard errors are clustered by courier (a courier's orders are not independent).
# Outputs:
#   output/tables/main_coefs.csv    one row per model x term
#   output/tables/main_stats.csv    one row per model: N, couriers, R2, controls
#   output/logs/05_models.txt       full regression output
# Run from the project root:  Rscript R/05_models.R
# =============================================================================

suppressPackageStartupMessages({library(data.table); library(fixest)})
dir.create("output/tables", showWarnings = FALSE, recursive = TRUE)
dir.create("output/logs",   showWarnings = FALSE, recursive = TRUE)
sink("output/logs/05_models.txt", split = TRUE)

d <- readRDS("data/processed/orders_clean.rds")[in_sample == TRUE]
d[, late_pp := 100 * late]
# Prep time is missing for 1.4% of orders: fill with 0 and add the missing indicator,
# so those orders stay in the model (the indicator absorbs their average difference).
d[, prep_min_f := fifelse(is.na(prep_min), 0, prep_min)]

models <- list(
  "(1) No controls"               = feols(late_pp ~ i(workload_grp, ref = "1"), d, cluster = ~courier_id),
  "(2) + Distance, area, hour"    = feols(late_pp ~ i(workload_grp, ref = "1") + distance_km | da_id + day_hour,
                                          d, cluster = ~courier_id),
  "(3) + Courier"                 = feols(late_pp ~ i(workload_grp, ref = "1") + distance_km | da_id + day_hour + courier_id,
                                          d, cluster = ~courier_id),
  "(4) + Pickup distance, prep"   = feols(late_pp ~ i(workload_grp, ref = "1") + distance_km + pickup_km +
                                            prep_min_f + prep_missing | da_id + day_hour + courier_id,
                                          d, cluster = ~courier_id)
)

etable(models, digits = 3, fitstat = ~ n + r2 + wr2)

# --- Save coefficients and model statistics ----------------------------------------
coefs <- rbindlist(lapply(names(models), function(m) {
  ct <- coeftable(models[[m]])
  data.table(model = m, term = rownames(ct), estimate = ct[, 1], se = ct[, 2],
             ci_low = ct[, 1] - 1.96 * ct[, 2], ci_high = ct[, 1] + 1.96 * ct[, 2], p = ct[, 4])
}))
coefs[, term := sub("workload_grp::", "workload_", term)]
fwrite(coefs, "output/tables/main_coefs.csv")

fe_of <- function(m) { f <- m$fixef_vars; if (is.null(f)) character(0) else f }
stats <- rbindlist(lapply(names(models), function(m) {
  x <- models[[m]]
  used <- if (is.null(x$obs_selection$obsRemoved)) d else d[x$obs_selection$obsRemoved]
  data.table(model = m, n_orders = nobs(x), n_couriers = uniqueN(used$courier_id),
             r2 = r2(x, "r2"), within_r2 = if (length(fe_of(x))) r2(x, "wr2") else NA_real_,
             area_fe = "da_id" %in% fe_of(x), hour_fe = "day_hour" %in% fe_of(x),
             courier_fe = "courier_id" %in% fe_of(x),
             baseline_late = 100 * used[workload_grp == "1", mean(late)])
}))
fwrite(stats, "output/tables/main_stats.csv")
print(stats)

cat("\nNote: singleton fixed effects are dropped by fixest (couriers with a single order).\n")
sink()
