# =============================================================================
# bundle_functions.R
# Shared functions for the causal bundling analysis, used by R/09_bundling.R
# (main estimates and bootstrap) and R/11_bundle_robustness.R (robustness checks).
# Use with:  source("R/bundle_functions.R")
#
# Method (regression imputation of the solo counterfactual, separately by period):
#   1. Fit models of courier minutes, customer wait and lateness on SOLO orders.
#   2. Predict each bundled order's solo outcomes.
#   3. Customer cost  = actual wait - predicted solo wait (per order).
#      Courier saving = (sum of predicted solo times in the bundle - actual bundle
#                        span) / orders in the bundle.
#      Exchange rate  = extra customer minutes / courier minutes saved.
# The data must contain a `period` column ("Off-peak" / "Peak").
# =============================================================================

suppressPackageStartupMessages({library(data.table); library(fixest)})

# Order characteristics fixed before dispatch, plus area, day x hour and courier fixed effects.
# Pickup distance is deliberately left out (it is partly caused by bundling).
RHS_MAIN <- "distance_km + dist2 + prep_min_f + prep_missing | da_id + day_hour + courier_id"
OUTCOMES <- c(carry = "carry_min", wait = "duration_min", late = "late_pp")

# Adds analysis columns used by every bundling script
prepare_bundle_data <- function(d) {
  d[, `:=`(late_pp    = 100 * late,
           prep_min_f = fifelse(is.na(prep_min), 0, prep_min),
           dist2      = distance_km^2,
           period     = fifelse(peak == 1, "Peak", "Off-peak"))]
  d[, size_grp := factor(fcase(bundle_size == 1, "1", bundle_size == 2, "2", bundle_size == 3, "3",
                               bundle_size <= 6, "4-6", default = "7+"),
                         levels = c("1", "2", "3", "4-6", "7+"))]
  d
}

# Predicted solo outcomes (y0_carry, y0_wait, y0_late) for the bundled orders,
# with the solo models fitted separately in each period.
impute_solo <- function(dd, rhs = RHS_MAIN) {
  out <- list()
  for (p in c("Off-peak", "Peak")) {
    solo <- dd[period == p & bundled == 0]
    bun  <- dd[period == p & bundled == 1]
    for (k in names(OUTCOMES)) {
      m <- feols(as.formula(paste(OUTCOMES[[k]], "~", rhs)), solo, warn = FALSE, notes = FALSE)
      set(bun, j = paste0("y0_", k), value = predict(m, newdata = bun))
    }
    out[[p]] <- bun
  }
  rbindlist(out)
}

# One row per usable bundled order: its customer cost and its bundle's courier saving.
# A bundle is used only if it has no pre-booked order and every one of its orders
# is in the data with a prediction.
order_effects <- function(dd, rhs = RHS_MAIN) {
  b <- impute_solo(dd, rhs)
  comp <- b[bundle_prebook == 0,
            .(n = .N, n_pred = sum(!is.na(y0_carry)), solo_sum = sum(y0_carry),
              span_min = (bundle_end[1] - bundle_start[1]) / 60, size = bundle_size[1]),
            by = .(courier_id, bundle_id)]
  comp <- comp[n == size & n_pred == n]
  comp[, saved_per_order := (solo_sum - span_min) / n]
  b <- merge(b, comp[, .(courier_id, bundle_id, saved_per_order)], by = c("courier_id", "bundle_id"))
  b <- b[!is.na(y0_wait) & !is.na(y0_late)]
  b[, `:=`(extra_wait = duration_min - y0_wait,
           extra_late = late_pp      - y0_late)]
  b
}

summarise_effects <- function(b) {
  b[, .(orders = .N,
        saved_min      = mean(saved_per_order),   # courier minutes saved per bundled order
        extra_wait_min = mean(extra_wait),        # extra customer minutes per bundled order
        extra_late_pp  = mean(extra_late),        # extra late-delivery risk, percentage points
        rate           = mean(extra_wait) / mean(saved_per_order))]   # customer min per courier min saved
}

# Estimates for all bundled orders, off-peak and peak
estimates <- function(dd, rhs = RHS_MAIN) {
  b <- order_effects(dd, rhs)
  res <- rbind(cbind(group = "All", summarise_effects(b)),
               cbind(group = "Off-peak", summarise_effects(b[period == "Off-peak"])),
               cbind(group = "Peak", summarise_effects(b[period == "Peak"])))
  list(b = b, res = res)
}

# Flattens the estimates into a named vector, adding peak minus off-peak gaps
as_vector <- function(res) {
  ms <- c("saved_min", "extra_wait_min", "extra_late_pp", "rate")
  v <- unlist(lapply(ms, function(s) setNames(res[[s]], paste0(res$group, ":", s))))
  for (s in ms) v[paste0("Gap:", s)] <- res[group == "Peak"][[s]] - res[group == "Off-peak"][[s]]
  v
}
