# =============================================================================
# 08_robustness.R  (Phase 6: sensitivity checks)
# Each check re-runs the headline model with one change and is compared with the
# main result. Standard errors clustered by courier (no bootstrap needed here).
#
# Check 1 - Alternative peak windows
#   Main definition: the on-demand order peaks in Meituan's data paper (Wang et
#   al., 2025, sec. 4), 10:45-13:00 and 17:00-19:00. Alternative: the meal-time
#   windows 11:00-14:00 and 17:00-20:00 used by the group in Milestones 3-4
#   (column peak_meal). The off-peak / peak comparison is run under both.
#
# Check 2 - Workload measured as orders per delivery wave (Lu et al., 2026)
#   A wave counts every order in the courier's trip, including orders accepted
#   AFTER this one. Grouped 1, 2, 3, 4-6, 7+. Run for all orders and by period,
#   then once with BOTH measures, to see which one carries the association.
#
# Check 3 - Restaurant fixed effects
#   Adds one dummy per restaurant (poi_id), so orders are also compared within
#   the same restaurant: slow or busy kitchens cannot drive the result.
#
# Outputs:
#   output/tables/robust_peak_windows.csv   check 1: workload effects by period, both definitions
#   output/tables/robust_wave.csv           check 2: wave-size effects (and the both-measures model)
#   output/tables/robust_restaurant.csv     check 3: headline vs restaurant FE, all / off-peak / peak
#   output/logs/08_robustness.txt           full log
# Run from the project root:  Rscript R/08_robustness.R
# =============================================================================

suppressPackageStartupMessages({library(data.table); library(fixest)})
dir.create("output/tables", showWarnings = FALSE, recursive = TRUE)
dir.create("output/logs",   showWarnings = FALSE, recursive = TRUE)
sink("output/logs/08_robustness.txt", split = TRUE)

d <- readRDS("data/processed/orders_clean.rds")[in_sample == TRUE]
d[, late_pp := 100 * late]
wl_terms <- c("workload_grp::2", "workload_grp::3", "workload_grp::4+")
f_main <- late_pp ~ i(workload_grp, ref = "1") + distance_km | da_id + day_hour + courier_id

# --- Check 1: alternative peak windows ----------------------------------------------
cat("==== Check 1: peak windows ====\n")
cat("Share of orders at peak - main (Meituan):", round(mean(d$peak), 3),
    "| meal-time (Milestones 3-4):", round(mean(d$peak_meal), 3), "\n")
print(d[, .N, keyby = .(main = peak, meal = peak_meal)])

run_by_period <- function(peak_var, label) {
  out <- list()
  for (p in 0:1) {
    sub <- d[get(peak_var) == p]
    m <- feols(f_main, sub, cluster = ~courier_id)
    ct <- coeftable(m)[wl_terms, ]
    out[[p + 1]] <- data.table(definition = label, period = c("Off-peak", "Peak")[p + 1],
                               term = sub("workload_grp::", "workload_", wl_terms),
                               estimate = ct[, 1], se = ct[, 2],
                               ci_low = ct[, 1] - 1.96 * ct[, 2], ci_high = ct[, 1] + 1.96 * ct[, 2],
                               n_orders = nobs(m),
                               baseline_late = 100 * sub[workload_grp == "1", mean(late)])
  }
  # Formal test of the difference: fully interacted model (as in 06_peak.R).
  # day_hour^peak because, with Meituan's windows, hour 10 contains both periods.
  d[, pk := get(peak_var)]
  m_int <- feols(late_pp ~ i(workload_grp, ref = "1") + i(workload_grp, pk, ref = "1") +
                   distance_km + distance_km:pk | da_id^pk + day_hour^pk + courier_id^pk,
                 d, cluster = ~courier_id)
  gt <- grep("workload_grp::.*:pk", names(coef(m_int)), value = TRUE)
  ct <- coeftable(m_int)[gt, ]
  gap <- data.table(definition = label, period = "Peak minus off-peak",
                    term = sub("workload_grp::", "workload_", sub(":pk$", "", gt)),
                    estimate = ct[, 1], se = ct[, 2],
                    ci_low = ct[, 1] - 1.96 * ct[, 2], ci_high = ct[, 1] + 1.96 * ct[, 2],
                    n_orders = nobs(m_int), baseline_late = NA_real_)
  w <- wald(m_int, keep = "workload_grp::.*:pk", print = FALSE)
  cat(sprintf("%s: joint test of the three peak differences F = %.1f, p = %.2g\n", label, w$stat, w$p))
  rbind(rbindlist(out), gap)
}

res <- rbind(run_by_period("peak", "Main (Meituan): 10:45-13:00, 17:00-19:00"),
             run_by_period("peak_meal", "Meal-time: 11:00-14:00, 17:00-20:00"))
fwrite(res, "output/tables/robust_peak_windows.csv")
print(res[, .(definition, period, term, estimate = round(estimate, 2), se = round(se, 2), n_orders)])

# Helper: tidy selected coefficients of a model
tidy_terms <- function(m, keep, check, sample) {
  ct <- coeftable(m)
  keep <- intersect(keep, rownames(ct))
  data.table(check = check, sample = sample, term = keep,
             estimate = ct[keep, 1], se = ct[keep, 2],
             ci_low = ct[keep, 1] - 1.96 * ct[keep, 2], ci_high = ct[keep, 1] + 1.96 * ct[keep, 2],
             n_orders = nobs(m))
}
samples <- list("All" = d, "Off-peak" = d[peak == 0], "Peak" = d[peak == 1])

# --- Check 2: orders per delivery wave --------------------------------------------------
cat("\n==== Check 2: orders per delivery wave ====\n")
d[, wave_grp := cut(wave_size, c(0, 1, 2, 3, 6, Inf), labels = c("1", "2", "3", "4-6", "7+"))]
cat("Share of orders by wave size group (%):\n"); print(round(100 * prop.table(table(d$wave_grp)), 1))
cat("Share of single orders at acceptance that end up in a multi-order wave:",
    round(100 * d[workload == 1, mean(wave_size > 1)], 1), "%\n")
samples <- list("All" = d, "Off-peak" = d[peak == 0], "Peak" = d[peak == 1])   # now with wave_grp
wave_terms <- paste0("wave_grp::", c("2", "3", "4-6", "7+"))
f_wave <- late_pp ~ i(wave_grp, ref = "1") + distance_km | da_id + day_hour + courier_id
wave_res <- rbindlist(lapply(names(samples), function(s)
  tidy_terms(feols(f_wave, samples[[s]], cluster = ~courier_id), wave_terms, "Orders per wave", s)))
# Both measures in one model: does load at acceptance matter beyond the size of the trip?
m_both <- feols(late_pp ~ i(workload_grp, ref = "1") + i(wave_grp, ref = "1") + distance_km |
                  da_id + day_hour + courier_id, d, cluster = ~courier_id)
both_res <- tidy_terms(m_both, c(wl_terms, wave_terms), "Both measures together", "All")
wave_out <- rbind(wave_res, both_res)
wave_out[, baseline_late := NA_real_]
wave_out[check == "Orders per wave", baseline_late := c(
  "All" = 100 * d[wave_grp == "1", mean(late)], "Off-peak" = 100 * d[peak == 0 & wave_grp == "1", mean(late)],
  "Peak" = 100 * d[peak == 1 & wave_grp == "1", mean(late)])[sample]]
wave_out[, term := sub("workload_grp::", "workload_", sub("wave_grp::", "wave_", term))]
fwrite(wave_out, "output/tables/robust_wave.csv")
print(wave_out[, .(check, sample, term, estimate = round(estimate, 2), se = round(se, 2), n_orders)])

# --- Check 3: restaurant fixed effects --------------------------------------------------
cat("\n==== Check 3: restaurant fixed effects ====\n")
f_rest <- late_pp ~ i(workload_grp, ref = "1") + distance_km | da_id + day_hour + courier_id + poi_id
rest_res <- rbindlist(lapply(names(samples), function(s) rbind(
  tidy_terms(feols(f_main, samples[[s]], cluster = ~courier_id), wl_terms, "Headline", s),
  tidy_terms(feols(f_rest, samples[[s]], cluster = ~courier_id), wl_terms, "+ Restaurant fixed effects", s))))
rest_res[, term := sub("workload_grp::", "workload_", term)]
fwrite(rest_res, "output/tables/robust_restaurant.csv")
print(rest_res[, .(check, sample, term, estimate = round(estimate, 2), se = round(se, 2), n_orders)])
sink()
