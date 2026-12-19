# =============================================================================
# 09_bundling.R  (Phase 7: the causal question - what bundling costs and saves)
#
# Question: when a Meituan courier carries several orders at once, how much courier
# time does bundling save per order, how much extra waiting does it add for each
# customer, and how does that exchange rate differ between peak and off-peak hours?
#
# Treatment: bundled = 1 if the order shared the courier with at least one other order
#   at some point between acceptance and delivery (see 03_clean.R, section 4b).
#   Solo orders (bundled = 0) are the comparison group.
#
# Estimand: average effect on the bundled orders (ATT): for the bundles Meituan
#   actually made, actual outcome minus what the same orders would have had solo.
#
# Method (regression imputation, run separately for off-peak and peak):
#   1. On SOLO orders only, fit fixed-effects models of
#        carry_min     courier minutes, accepted -> delivered
#        duration_min  customer wait, order placed -> delivered
#        late_pp       late x 100 (vs the promised time)
#      on order characteristics fixed before dispatch (restaurant -> customer
#      distance and its square, expected preparation time) with delivery-area,
#      day x hour and courier fixed effects.
#   2. Predict each bundled order's SOLO outcomes from these models.
#   3. Customer cost  = actual wait - predicted solo wait            (per order)
#      Courier saving = (sum of predicted solo carry times in the bundle
#                        - actual bundle span, first acceptance -> last delivery)
#                       / orders in the bundle                       (per order)
#      Exchange rate  = extra customer minutes / courier minutes saved.
#   Pickup distance is NOT a control: the courier is close to the restaurant partly
#   BECAUSE of the orders already carried, which is how bundling saves time
#   (controlling for it would remove part of the effect - a bad control).
#   Bundles containing a pre-booked order are left out of the courier-time measure
#   (pre-booked orders are not in the analysis sample, so their solo time is unknown).
#
# Cross-checks:
#   - Direct fixed-effects regression of wait / lateness on `bundled`, with
#     area x hour fixed effects (same-area, same-hour comparisons).
#   - Sensitivity to unobserved confounding: Oster (2019) delta, i.e. how strong
#     unobserved confounders would need to be, relative to the observed controls,
#     to push the wait effect to zero.
#   - Courier-cluster bootstrap CIs (resample couriers, keep their orders together).
#
# Outputs:
#   output/tables/bundle_overview.csv        orders, outcomes and controls by period x bundled
#   output/tables/exchange_rate.csv          main estimates with bootstrap 95% CIs
#   output/tables/exchange_by_size.csv       same estimates by bundle size (point estimates)
#   output/tables/bundle_regression.csv      direct FE regressions (clustered SEs)
#   output/tables/bundle_sensitivity.csv     Oster delta for the wait effect
#   output/tables/exchange_draws.csv         every bootstrap draw
#   output/logs/09_bundling.txt              full log
# Run from the project root:  Rscript R/09_bundling.R
# For a quick test set N_BOOT (e.g. N_BOOT=20); results then go to *_test files.
# =============================================================================

suppressPackageStartupMessages({library(data.table); library(fixest)})
source("R/bundle_functions.R")   # impute_solo(), order_effects(), estimates(), ...
dir.create("output/tables", showWarnings = FALSE, recursive = TRUE)
dir.create("output/logs",   showWarnings = FALSE, recursive = TRUE)
B <- as.integer(Sys.getenv("N_BOOT", "1000"))
suffix <- if (B < 1000) "_test" else ""
sink(paste0("output/logs/09_bundling", suffix, ".txt"), split = TRUE)
setFixest_notes(FALSE)

d <- prepare_bundle_data(readRDS("data/processed/orders_clean.rds")[in_sample == TRUE])
setkey(d, courier_id)

# --- 1. Overview: who is bundled, and do the groups overlap? ---------------------------
cat("==== 1. Orders by period and bundling ====\n")
overview <- d[, .(orders = .N, couriers = uniqueN(courier_id),
                  late_rate = mean(late), wait_min = mean(duration_min), carry_min = mean(carry_min),
                  promised_min = mean(promised_min), distance_km = mean(distance_km),
                  prep_min = mean(prep_min, na.rm = TRUE), pickup_km = mean(pickup_km)),
              keyby = .(period, bundled)]
overview[, share_of_period := orders / sum(orders), by = period]
print(overview, digits = 3)
fwrite(overview, "output/tables/bundle_overview.csv")
cat("\nOrders by bundle size and period:\n")
print(dcast(d[, .N, by = .(period, size_grp)], size_grp ~ period, value.var = "N"))

# --- 2. Core estimator ----------------------------------------------------------------
# Functions in R/bundle_functions.R; solo-model formula RHS_MAIN, outcomes OUTCOMES.
f_of <- function(y) as.formula(paste(y, "~", RHS_MAIN))
outcomes <- OUTCOMES

cat("\n==== 2. Exchange rate: point estimates ====\n")
est <- estimates(d)
b   <- est$b
n_bundled <- d[bundled == 1, .N]
cat(sprintf("Bundled orders: %s | with predictions and an eligible bundle: %s (%.1f%%)\n",
            format(n_bundled, big.mark = ","), format(nrow(b), big.mark = ","), 100 * nrow(b) / n_bundled))
cat("Bundled orders dropped, by reason:\n")
bb <- impute_solo(d)
cat("  bundle contains a pre-booked order:", bb[bundle_prebook == 1, .N], "\n")
cat("  no solo prediction (courier or hour never seen solo in that period):",
    bb[bundle_prebook == 0 & (is.na(y0_carry) | is.na(y0_wait)), .N], "\n")
print(est$res, digits = 3)

by_size <- b[, summarise_effects(.SD), keyby = .(period, size_grp)]
by_size <- rbind(by_size, cbind(period = "All", b[, summarise_effects(.SD), keyby = size_grp]))
cat("\nBy bundle size:\n"); print(by_size, digits = 3)
fwrite(by_size, "output/tables/exchange_by_size.csv")

# Check the solo models fit reasonably (out-of-period predictions are never used)
cat("\nSolo-model fit (R2 on solo orders):\n")
for (p in c("Off-peak", "Peak")) for (k in names(outcomes)) {
  m <- feols(f_of(outcomes[[k]]), d[period == p & bundled == 0], warn = FALSE)
  cat(sprintf("  %-8s %-13s R2 = %.3f  N = %s\n", p, outcomes[[k]], r2(m, "r2"), format(nobs(m), big.mark = ",")))
}

# --- 3. Cross-check: direct fixed-effects regressions ----------------------------------
# Same-area, same-hour comparisons (da_id^day_hour), within courier.
cat("\n==== 3. Direct regressions: bundled vs solo ====\n")
ctrl <- "bundled + distance_km + dist2 + prep_min_f + prep_missing | da_id^day_hour + courier_id"
reg <- list()
for (y in c("duration_min", "late_pp", "late_min")) for (p in c("All", "Off-peak", "Peak")) {
  sub <- if (p == "All") d else d[period == p]
  m <- feols(as.formula(paste(y, "~", ctrl)), sub, cluster = ~courier_id)
  ct <- coeftable(m)["bundled", ]
  reg[[length(reg) + 1]] <- data.table(outcome = y, sample = p, estimate = ct[1], se = ct[2],
                                       ci_low = ct[1] - 1.96 * ct[2], ci_high = ct[1] + 1.96 * ct[2],
                                       n_orders = nobs(m))
}
reg <- rbindlist(reg)
# Formal peak vs off-peak test for the wait effect (all coefficients and FE differ by period)
m_int <- feols(duration_min ~ bundled + bundled:peak + (distance_km + dist2 + prep_min_f + prep_missing):peak +
                 distance_km + dist2 + prep_min_f + prep_missing | da_id^day_hour^peak + courier_id^peak,
               d, cluster = ~courier_id)
ct <- coeftable(m_int)["bundled:peak", ]
reg <- rbind(reg, data.table(outcome = "duration_min", sample = "Peak minus off-peak", estimate = ct[1],
                             se = ct[2], ci_low = ct[1] - 1.96 * ct[2], ci_high = ct[1] + 1.96 * ct[2],
                             n_orders = nobs(m_int)))
print(reg, digits = 3)
fwrite(reg, "output/tables/bundle_regression.csv")
cat("Note: these regressions average over ALL orders (bundled and solo), while the imputation\n",
    "estimates average over bundled orders only (ATT); the two need not be equal.\n")

# --- 4. Sensitivity to unobserved confounding (Oster 2019) ------------------------------
# delta = how strong unobserved confounders must be, relative to the observed controls,
# to make the effect zero. |delta| > 1 is the usual benchmark for a robust result.
# Approximation: delta = b_long (R2_long - R2_short) / ((b_short - b_long) (R2max - R2_long)),
# with R2max = min(1, 1.3 x R2_long).
cat("\n==== 4. Oster delta for the wait effect ====\n")
sens <- rbindlist(lapply(c("All", "Off-peak", "Peak"), function(p) {
  sub <- if (p == "All") d else d[period == p]
  ms <- feols(duration_min ~ bundled, sub)
  ml <- feols(as.formula(paste("duration_min ~", ctrl)), sub)
  bs <- coef(ms)[["bundled"]]; bl <- coef(ml)[["bundled"]]
  r2s <- r2(ms, "r2"); r2l <- r2(ml, "r2"); r2max <- min(1, 1.3 * r2l)
  data.table(sample = p, b_short = bs, b_long = bl, r2_short = r2s, r2_long = r2l, r2_max = r2max,
             delta = bl * (r2l - r2s) / ((bs - bl) * (r2max - r2l)))
}))
print(sens, digits = 3)
fwrite(sens, "output/tables/bundle_sensitivity.csv")

# --- 5. Courier-cluster bootstrap ------------------------------------------------------
rows_by_courier <- split(seq_len(nrow(d)), d$courier_id)
nC <- length(rows_by_courier)
boot_once <- function() {
  s   <- sample.int(nC, nC, replace = TRUE)
  idx <- rows_by_courier[s]
  bd  <- d[unlist(idx, use.names = FALSE)]
  bd[, courier_id := rep.int(seq_along(s), lengths(idx))]   # a courier drawn twice = two couriers
  as_vector(estimates(bd)$res)
}
cat("\nRunning", B, "courier-cluster bootstrap replications...\n")
set.seed(1)
t0 <- Sys.time()
draws <- do.call(rbind, lapply(seq_len(B), function(i) {
  if (i %% 50 == 0) cat("  rep", i, "-", round(difftime(Sys.time(), t0, units = "mins"), 1), "min\n")
  boot_once()
}))
cat("Bootstrap time:", round(difftime(Sys.time(), t0, units = "mins"), 1), "min\n")
fwrite(as.data.table(draws), paste0("output/tables/exchange_draws", suffix, ".csv"))

point <- as_vector(est$res)
ci <- data.table(term = names(point), estimate = point,
                 ci_low  = apply(draws, 2, quantile, 0.025, na.rm = TRUE),
                 ci_high = apply(draws, 2, quantile, 0.975, na.rm = TRUE),
                 boot_se = apply(draws, 2, sd, na.rm = TRUE), B = B)
ci[, c("group", "measure") := tstrsplit(term, ":", fixed = TRUE)]
ci <- merge(ci, est$res[, .(group, orders)], by = "group", all.x = TRUE, sort = FALSE)
setcolorder(ci, c("group", "measure", "estimate", "ci_low", "ci_high", "boot_se", "orders", "B", "term"))
fwrite(ci, paste0("output/tables/exchange_rate", suffix, ".csv"))
cat("\n==== Exchange rate with 95% bootstrap CIs ====\n")
print(ci[, .(group, measure, estimate, ci_low, ci_high)], digits = 3)
sink()
