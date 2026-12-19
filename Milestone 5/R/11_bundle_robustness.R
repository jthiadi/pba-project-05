# =============================================================================
# 11_bundle_robustness.R  (Phase 8: headline table, hypothesis tests, robustness)
#
# 1. Headline table (the Milestone 4 table, updated for the causal question):
#    regressions of the two sides of the trade-off on `bundled`, adding controls in stages.
#      Panel A  customer wait (minutes, order placed -> delivered)
#      Panel B  courier minutes per order (bundle: first acceptance -> last delivery,
#               divided by its orders; solo: acceptance -> delivery). Bundles containing a
#               pre-booked order are left out of panel B.
#      (1) no controls
#      (2) + distance (and its square), expected prep time, delivery-area and day x hour FE
#      (3) + courier FE
#      (4) area x day x hour FE instead of separate area and hour FE   <- headline
#    Standard errors clustered by courier.
#
# 2. Hypothesis tests (peak vs off-peak), each with a null hypothesis and a p-value:
#      H1  bundling adds the same customer wait at peak and off-peak
#      H2  bundling saves the same courier minutes at peak and off-peak
#      (fully interacted models: every coefficient and fixed effect differs by period)
#      H3  the exchange rate is the same at peak and off-peak
#      (courier-cluster bootstrap from R/09_bundling.R: two-sided bootstrap p-value)
#
# 3. Robustness of the exchange rate (R/bundle_functions.R estimator, point estimates):
#      main | meal-time peak windows | drop extreme orders | restaurant FE in the solo
#      models | area x day x hour FE in the solo models
#
# Outputs:
#   output/tables/bundle_headline.csv       staged regressions (both panels)
#   output/tables/bundle_headline_stats.csv one row per column: N, couriers, R2, controls
#   output/tables/bundle_tests.csv          H1-H3: estimate, CI, test statistic, p-value
#   output/tables/robust_exchange.csv       exchange rate under each robustness check
#   output/logs/11_bundle_robustness.txt    full log
# Run from the project root, AFTER R/09_bundling.R:  Rscript R/11_bundle_robustness.R
# =============================================================================

suppressPackageStartupMessages({library(data.table); library(fixest)})
source("R/bundle_functions.R")
dir.create("output/tables", showWarnings = FALSE, recursive = TRUE)
dir.create("output/logs",   showWarnings = FALSE, recursive = TRUE)
sink("output/logs/11_bundle_robustness.txt", split = TRUE)
setFixest_notes(FALSE)

d <- prepare_bundle_data(readRDS("data/processed/orders_clean.rds")[in_sample == TRUE])
d[, courier_min := fifelse(bundle_prebook == 0, (bundle_end - bundle_start) / 60 / bundle_size, NA_real_)]

# --- 1. Headline table: staged controls -------------------------------------------------
cat("==== 1. Headline table ====\n")
ctrl <- "distance_km + dist2 + prep_min_f + prep_missing"
specs <- c(
  "(1) No controls"           = "bundled",
  "(2) + Trip, area, hour"    = paste("bundled +", ctrl, "| da_id + day_hour"),
  "(3) + Courier"             = paste("bundled +", ctrl, "| da_id + day_hour + courier_id"),
  "(4) Area x hour, courier"  = paste("bundled +", ctrl, "| da_id^day_hour + courier_id"))
panels <- c("A. Customer wait (min)" = "duration_min", "B. Courier minutes per order" = "courier_min")

head_rows <- list(); stat_rows <- list()
for (pn in names(panels)) {
  y <- panels[[pn]]
  sub <- d[!is.na(get(y))]
  ms <- lapply(specs, function(s) feols(as.formula(paste(y, "~", s)), sub, cluster = ~courier_id))
  print(etable(ms, keep = "bundled", digits = 3, fitstat = ~ n + r2))
  for (m in names(ms)) {
    ct <- coeftable(ms[[m]])["bundled", ]
    head_rows[[length(head_rows) + 1]] <- data.table(
      panel = pn, model = m, estimate = ct[1], se = ct[2],
      ci_low = ct[1] - 1.96 * ct[2], ci_high = ct[1] + 1.96 * ct[2], p = ct[4])
    used <- sub[obs(ms[[m]])]
    stat_rows[[length(stat_rows) + 1]] <- data.table(
      panel = pn, model = m, n_orders = nobs(ms[[m]]), n_couriers = uniqueN(used$courier_id),
      r2 = r2(ms[[m]], "r2"), solo_mean = used[bundled == 0, mean(get(y))])
  }
}
head_tab <- rbindlist(head_rows); stats <- rbindlist(stat_rows)
fwrite(head_tab, "output/tables/bundle_headline.csv")
fwrite(stats, "output/tables/bundle_headline_stats.csv")
print(head_tab, digits = 3); print(stats, digits = 3)

# --- 2. Hypothesis tests: peak vs off-peak ----------------------------------------------
cat("\n==== 2. Hypothesis tests ====\n")
interacted <- function(y) {
  sub <- d[!is.na(get(y))]
  f <- as.formula(paste(y, "~ bundled + bundled:peak + (", ctrl, "):peak +", ctrl,
                        "| da_id^day_hour^peak + courier_id^peak"))
  m <- feols(f, sub, cluster = ~courier_id)
  ct <- coeftable(m)["bundled:peak", ]
  data.table(estimate = ct[1], se = ct[2], ci_low = ct[1] - 1.96 * ct[2], ci_high = ct[1] + 1.96 * ct[2],
             statistic = ct[3], p = ct[4], method = "Fully interacted regression, t-test (clustered by courier)")
}
tests <- rbind(
  cbind(hypothesis = "H1", null = "Bundling adds the same customer wait at peak and off-peak",
        measure = "Peak minus off-peak effect on customer wait (min)", interacted("duration_min")),
  cbind(hypothesis = "H2", null = "Bundling changes courier minutes per order equally at peak and off-peak",
        measure = "Peak minus off-peak effect on courier minutes per order", interacted("courier_min")))

# H3 from the bootstrap draws of R/09_bundling.R (full run if available, else the test run)
draws_file <- if (file.exists("output/tables/exchange_draws.csv")) "output/tables/exchange_draws.csv" else "output/tables/exchange_draws_test.csv"
if (file.exists(draws_file)) {
  dr <- fread(draws_file)
  ex <- fread(sub("exchange_draws", "exchange_rate", draws_file))
  gap <- dr[["Gap:rate"]]
  boot_p <- min(1, 2 * min(mean(gap <= 0), mean(gap >= 0)))
  tests <- rbind(tests, data.table(
    hypothesis = "H3", null = "The exchange rate is the same at peak and off-peak",
    measure = "Peak minus off-peak exchange rate (customer min per courier min)",
    estimate = ex[term == "Gap:rate", estimate], se = sd(gap),
    ci_low = ex[term == "Gap:rate", ci_low], ci_high = ex[term == "Gap:rate", ci_high],
    statistic = NA_real_, p = boot_p,
    method = sprintf("Courier-cluster bootstrap, %d draws; two-sided p = 2 x share of draws on the other side of zero%s",
                     length(gap), if (length(gap) == 1000) "" else " (TEST RUN)")))
  cat("H3 uses", draws_file, "\n")
}
fwrite(tests, "output/tables/bundle_tests.csv")
print(tests[, .(hypothesis, estimate, ci_low, ci_high, p)], digits = 3)

# --- 3. Robustness of the exchange rate --------------------------------------------------
cat("\n==== 3. Robustness of the exchange rate ====\n")
run_check <- function(label, dd, rhs = RHS_MAIN) {
  cat("  running:", label, "\n")
  cbind(check = label, estimates(dd, rhs)$res)
}
d_meal <- copy(d)[, period := fifelse(peak_meal == 1, "Peak", "Off-peak")]
robust <- rbind(
  run_check("Main", d),
  run_check("Meal-time peak windows (11:00-14:00, 17:00-20:00)", d_meal),
  run_check("Drop extreme orders (over 180 min or 15 km)", d[extreme == FALSE]),
  run_check("Restaurant fixed effects in solo models", d,
            "distance_km + dist2 + prep_min_f + prep_missing | da_id + day_hour + courier_id + poi_id"),
  run_check("Area x day x hour fixed effects in solo models", d,
            "distance_km + dist2 + prep_min_f + prep_missing | da_id^day_hour + courier_id"))
fwrite(robust, "output/tables/robust_exchange.csv")
print(robust, digits = 3)
sink()
