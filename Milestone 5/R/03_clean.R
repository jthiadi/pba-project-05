# =============================================================================
# 03_clean.R  (Phase 2: clean the data and build the analysis variables)
# Input : data/raw/all_waybill_info_meituan_0322.csv, courier_wave_info_meituan.csv,
#         dispatch_rider_meituan.csv
# Output: data/processed/orders_clean.rds      one row per accepted order (all valid orders;
#                                               use in_sample == TRUE for the analysis)
#         data/processed/orders_clean.csv      same data as CSV
#         data/processed/sample_log.csv        how many orders each step keeps
#         output/tables/workload_check.csv     our workload vs Meituan's dispatch snapshots
#         output/logs/03_clean.txt             full printed log
# Variable definitions: codebook.md
# Run from the project root:  Rscript R/03_clean.R
# =============================================================================

suppressPackageStartupMessages(library(data.table))
dir.create("data/processed", showWarnings = FALSE, recursive = TRUE)
dir.create("output/tables",  showWarnings = FALSE, recursive = TRUE)
dir.create("output/logs",    showWarnings = FALSE, recursive = TRUE)
sink("output/logs/03_clean.txt", split = TRUE)

sample_log <- data.table(step = character(), n_orders = integer())
log_step <- function(step, n) {
  sample_log <<- rbind(sample_log, data.table(step = step, n_orders = n))
  cat(sprintf("  %-55s %s\n", step, format(n, big.mark = ",")))
}

# Straight-line (haversine) distance in km. Raw coordinates are degrees x 1e6.
haversine_km <- function(lat1, lng1, lat2, lng2) {
  to_rad <- pi / 180 / 1e6
  lat1 <- lat1 * to_rad; lat2 <- lat2 * to_rad
  dlat <- lat2 - lat1;   dlng <- (lng2 - lng1) * to_rad
  a <- sin(dlat / 2)^2 + cos(lat1) * cos(lat2) * sin(dlng / 2)^2
  2 * 6371 * asin(pmin(1, sqrt(a)))
}

# Number of a courier's orders "in hand" at time t:
#   accepted at or before t  AND  not yet delivered at t  (grab <= t < arrive).
# Because grab < arrive for every order, this equals
#   #(grab <= t) - #(arrive <= t), which findInterval counts quickly on sorted vectors.
# A delivery completed at exactly t is therefore no longer in hand.
in_hand <- function(t, grab, arrive) {
  findInterval(t, sort(grab)) - findInterval(t, sort(arrive))
}

# --- 1. Load and keep one accepted row per order --------------------------------
cat("==== Sample construction ====\n")
wb <- fread("data/raw/all_waybill_info_meituan_0322.csv")
if (names(wb)[1] %in% c("V1", "")) wb[, 1 := NULL]
log_step("Raw waybill rows (dispatch records)", nrow(wb))
log_step("Unique orders", uniqueN(wb$order_id))

d <- wb[is_courier_grabbed == 1]          # exactly one accepted row per order (checked in 02)
stopifnot(!anyDuplicated(d$order_id))
log_step("Orders accepted by a courier", nrow(d))
rm(wb)

d <- d[arrive_time > 0]                   # 1 order has no delivery time
log_step("... with a valid delivery time", nrow(d))

# --- 2. Time variables (China Standard Time, UTC+8) ------------------------------
grab_cst <- as.POSIXct(d$grab_time, origin = "1970-01-01", tz = "Asia/Shanghai")
d[, day  := as.integer(format(grab_cst, "%Y%m%d"))]
d[, hour := as.integer(format(grab_cst, "%H"))]
d[, minute_of_day := hour * 60L + as.integer(format(grab_cst, "%M"))]
# Main definition: the on-demand order peaks reported in Meituan's data paper
# (Wang et al., 2025, sec. 4): 10:45-13:00 and 17:00-19:00, by acceptance time.
d[, peak := as.integer((minute_of_day >= 10 * 60 + 45 & minute_of_day < 13 * 60) |
                       (minute_of_day >= 17 * 60      & minute_of_day < 19 * 60))]
# Alternative (robustness check): the meal-time windows our group used in
# Milestones 3-4, 11:00-14:00 and 17:00-20:00.
d[, peak_meal := as.integer(hour %in% c(11:13, 17:19))]
d[, day_hour := day * 100L + hour]                   # used for day x hour fixed effects

# --- 3. Outcomes ------------------------------------------------------------------
d[, late         := as.integer(arrive_time > estimate_arrived_time)]
d[, late_min     := (arrive_time - estimate_arrived_time) / 60]   # negative = early
d[, duration_min := (arrive_time - platform_order_time) / 60]
d[, promised_min := (estimate_arrived_time - platform_order_time) / 60]

# --- 4. Main explanatory variable: workload at acceptance -------------------------
# Computed on ALL valid orders (including pre-booked ones), because a pre-booked
# order a courier is carrying still adds to their load.
d[, workload := in_hand(grab_time, grab_time, arrive_time), by = courier_id]
stopifnot(all(d$workload >= 1))           # the order itself is always in hand
d[, workload_grp := factor(pmin(workload, 4L), levels = 1:4, labels = c("1", "2", "3", "4+"))]

# --- 4b. Bundles: orders the courier carries at the same time -------------------------
# An order is "in hand" from acceptance to delivery, [grab_time, arrive_time).
# A bundle is a maximal run of a courier's orders whose in-hand periods overlap,
# directly or through a chain (A overlaps B, B overlaps C). Between two bundles the
# courier holds no order at all. A bundle of size 1 is a SOLO order: no other order
# was in hand at any moment between its acceptance and its delivery.
# Computed on ALL valid orders (pre-booked included), like workload.
setorder(d, courier_id, grab_time, arrive_time)
d[, prev_max_arrive := shift(cummax(arrive_time)), by = courier_id]
d[, bundle_id := cumsum(is.na(prev_max_arrive) | grab_time >= prev_max_arrive), by = courier_id]
d[, prev_max_arrive := NULL]
d[, `:=`(bundle_size    = .N,
         bundle_start   = min(grab_time),          # first acceptance in the bundle
         bundle_end     = max(arrive_time),        # last delivery in the bundle
         bundle_prebook = as.integer(any(is_prebook == 1))),
  by = .(courier_id, bundle_id)]
d[, bundled   := as.integer(bundle_size >= 2)]
d[, carry_min := (arrive_time - grab_time) / 60]   # courier time on this order: accepted -> delivered
# A solo order never shares the courier, so its workload at acceptance must be 1
stopifnot(d[bundled == 0, all(workload == 1)])

# --- 5. Controls -----------------------------------------------------------------------
d[, distance_km := haversine_km(sender_lat, sender_lng, recipient_lat, recipient_lng)]  # restaurant -> customer
d[, pickup_km   := haversine_km(grab_lat, grab_lng, sender_lat, sender_lng)]           # courier at acceptance -> restaurant
# Expected meal preparation: minutes from order to the platform's estimated "meal ready" time.
# 0 in the raw file means missing -> NA, plus an indicator so these orders can stay in models.
d[, prep_min     := fifelse(estimate_meal_prepare_time > 0,
                            (estimate_meal_prepare_time - platform_order_time) / 60, NA_real_)]
d[, prep_missing := as.integer(is.na(prep_min))]
d[, extreme := duration_min > 180 | distance_km > 15]   # flagged; dropped only in a robustness check

# --- 6. Delivery waves (alternative workload measure) -------------------------------
wv <- fread("data/raw/courier_wave_info_meituan.csv")
wv[, wave_size := lengths(regmatches(order_ids, gregexpr("[0-9]+", order_ids)))]
wave_map <- wv[, .(order_id = as.integer(unlist(regmatches(order_ids, gregexpr("[0-9]+", order_ids))))),
               by = .(courier_id, wave_id, wave_size)]
stopifnot(!anyDuplicated(wave_map$order_id))     # each order is in at most one wave
d <- merge(d, wave_map[, .(order_id, wave_id, wave_size)], by = "order_id", all.x = TRUE)
cat("  Orders not matched to a wave:", sum(is.na(d$wave_id)), "\n")
# The data clarification (Oct 2024) flags errors in wave_start_time, so rebuild it
# as the earliest acceptance among the wave's orders.
d[, wave_start := min(grab_time), by = .(courier_id, wave_id)]
d[, wave_end   := max(arrive_time), by = .(courier_id, wave_id)]

# --- 7. Analysis sample ---------------------------------------------------------------
d[, in_sample := is_prebook == 0]
log_step("Pre-booked orders (dropped from analysis, kept for workload)", sum(d$is_prebook == 1))
log_step("ANALYSIS SAMPLE: completed on-demand orders", sum(d$in_sample))
log_step("Couriers in analysis sample", uniqueN(d[in_sample == TRUE, courier_id]))
log_step("Extreme orders in sample (duration > 180 min or distance > 15 km)", sum(d[in_sample == TRUE, extreme]))
log_step("Orders in sample with missing prep time", sum(d[in_sample == TRUE, prep_missing]))
log_step("Solo orders in sample (bundle of one)", sum(d[in_sample == TRUE, bundled == 0]))
log_step("Bundled orders in sample (carried with others)", sum(d[in_sample == TRUE, bundled == 1]))
fwrite(sample_log, "data/processed/sample_log.csv")

# --- 8. Check the workload measure against Meituan's dispatch snapshots --------------
# dispatch_rider lists, at 24 dispatch moments, the orders each courier was carrying
# according to Meituan's own system. We count the same thing from our timestamps and compare.
cat("\n==== Workload check against dispatch snapshots ====\n")
dr <- fread("data/raw/dispatch_rider_meituan.csv")
if (names(dr)[1] %in% c("V1", "")) dr[, 1 := NULL]
dr[, snap_id := .I]
snap <- dr[, .(order_id = as.integer(unlist(regmatches(courier_waybills, gregexpr("[0-9]+", courier_waybills))))),
           by = .(snap_id, courier_id, dispatch_time)]
dr[, n_meituan := snap[, .N, by = snap_id][dr, on = "snap_id", fifelse(is.na(N), 0L, N)]]

# Our count for the same courier at the same moment
times <- d[, .(grab = list(grab_time), arrive = list(arrive_time)), by = courier_id]
dr <- merge(dr, times, by = "courier_id", all.x = TRUE)
dr[, n_ours := mapply(function(t, g, a) if (is.null(g)) 0L else in_hand(t, g, a),
                      dispatch_time, grab, arrive)]
dr[, c("grab", "arrive") := NULL]

# Order-level check: is each listed order "in hand" by our definition at that moment?
snap <- merge(snap, d[, .(order_id, courier_id_ours = courier_id, grab_time, arrive_time)],
              by = "order_id", all.x = TRUE)
snap[, ours_in_hand := !is.na(grab_time) & courier_id_ours == courier_id &
                       grab_time <= dispatch_time & arrive_time > dispatch_time]

check <- data.table(
  measure = c("Courier snapshots", "Snapshots where counts match exactly",
              "Snapshots where counts differ by at most 1", "Correlation of counts",
              "Mean count, Meituan", "Mean count, ours",
              "Orders listed by Meituan", "... that our rule also counts as in hand"),
  value = c(nrow(dr), mean(dr$n_ours == dr$n_meituan), mean(abs(dr$n_ours - dr$n_meituan) <= 1),
            cor(dr$n_ours, dr$n_meituan), mean(dr$n_meituan), mean(dr$n_ours),
            nrow(snap), mean(snap$ours_in_hand)))
check[, value := round(value, 4)]
print(check)
cat("\n  Cross-table (rows = Meituan count, cols = our count, capped at 6):\n")
print(table(meituan = pmin(dr$n_meituan, 6), ours = pmin(dr$n_ours, 6)))
fwrite(check, "output/tables/workload_check.csv")

# --- 9. Save ----------------------------------------------------------------------
keep <- c("order_id", "courier_id", "da_id", "poi_id", "day", "hour", "minute_of_day", "day_hour",
          "peak", "peak_meal",
          "is_weekend", "is_prebook", "in_sample", "extreme",
          "platform_order_time", "grab_time", "fetch_time", "arrive_time", "estimate_arrived_time",
          "late", "late_min", "duration_min", "promised_min",
          "workload", "workload_grp", "wave_id", "wave_size", "wave_start", "wave_end",
          "bundle_id", "bundle_size", "bundle_start", "bundle_end", "bundle_prebook", "bundled", "carry_min",
          "distance_km", "pickup_km", "prep_min", "prep_missing")
d <- d[, ..keep]
setorder(d, courier_id, grab_time)
saveRDS(d, "data/processed/orders_clean.rds")
fwrite(d, "data/processed/orders_clean.csv")   # same data as CSV, for viewing outside R

cat("\n==== Quick look at the analysis sample ====\n")
s <- d[in_sample == TRUE]
print(s[, .(orders = .N, share = round(.N / nrow(s), 3), late_rate = round(mean(late), 3),
            mean_duration = round(mean(duration_min), 1)), by = workload_grp][order(workload_grp)])
print(summary(s[, .(distance_km, pickup_km, prep_min, promised_min, wave_size)]))

cat("\n==== Bundles vs Meituan's delivery waves ====\n")
cat("  Orders by bundled status and period:\n")
print(s[, .(orders = .N, late_rate = round(mean(late), 3), mean_wait = round(mean(duration_min), 1),
            mean_carry = round(mean(carry_min), 1)), keyby = .(peak, bundled)])
cat("  Bundle size vs wave size (orders): exact match share =",
    round(s[!is.na(wave_size), mean(bundle_size == wave_size)], 3),
    "| correlation =", round(s[!is.na(wave_size), cor(bundle_size, wave_size)], 3), "\n")
cat("  Orders by bundle size (capped at 7):\n")
print(s[, .N, keyby = .(bundle_size = pmin(bundle_size, 7L))])
sink()
