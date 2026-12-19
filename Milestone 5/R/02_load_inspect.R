# =============================================================================
# 02_load_inspect.R  (Phase 1: load and understand the data)
# Loads the two raw Meituan files and checks them before any cleaning:
# columns, missing values, duplicates, date range, timestamp order, and how
# orders link to courier waves. Changes nothing in the data.
# Outputs:
#   output/tables/raw_column_summary.csv   one row per column of the waybill file
#   output/tables/raw_checks.csv           key counts used in the Data section
#   output/logs/02_load_inspect.txt        full printed log
# Run from the project root:  Rscript R/02_load_inspect.R
# =============================================================================

suppressPackageStartupMessages(library(data.table))

dir.create("output/tables", showWarnings = FALSE, recursive = TRUE)
dir.create("output/logs",   showWarnings = FALSE, recursive = TRUE)
log_file <- "output/logs/02_load_inspect.txt"
sink(log_file, split = TRUE)   # print to screen and to the log file

checks <- list()               # collects key numbers for raw_checks.csv
note <- function(name, value) { checks[[name]] <<- value; cat(sprintf("  %-45s %s\n", name, format(value, big.mark = ","))) }
section <- function(title) cat("\n==== ", title, " ====\n", sep = "")

# --- 1. Load ------------------------------------------------------------------
wb <- fread("data/raw/all_waybill_info_meituan_0322.csv")
wv <- fread("data/raw/courier_wave_info_meituan.csv")
if (names(wb)[1] %in% c("V1", "")) wb[, 1 := NULL]   # drop the pandas row-index column

section("Waybill file: size")
note("waybill_rows", nrow(wb))
note("waybill_columns", ncol(wb))
note("unique_order_id", uniqueN(wb$order_id))
note("unique_waybill_id", uniqueN(wb$waybill_id))
note("unique_courier_id", uniqueN(wb$courier_id[wb$is_courier_grabbed == 1]))
note("unique_da_id (delivery areas)", uniqueN(wb$da_id))
note("unique_poi_id (restaurants)", uniqueN(wb$poi_id))

# --- 2. Column summary --------------------------------------------------------
# Timestamps and coordinates use 0 for "missing", so count zeros as well as NAs.
col_summary <- rbindlist(lapply(names(wb), function(v) {
  x <- wb[[v]]
  data.table(column = v, type = class(x)[1],
             n_na = sum(is.na(x)), n_zero = sum(x == 0, na.rm = TRUE),
             n_unique = uniqueN(x),
             min = suppressWarnings(min(x, na.rm = TRUE)),
             max = suppressWarnings(max(x, na.rm = TRUE)))
}))
fwrite(col_summary, "output/tables/raw_column_summary.csv")
section("Waybill file: column summary (zeros = missing for times/coords)")
print(col_summary)

# --- 3. Dispatch records per order --------------------------------------------
# One order can be dispatched several times (offered to couriers who did not accept).
section("Dispatch records and acceptance")
note("rows_accepted (is_courier_grabbed==1)", sum(wb$is_courier_grabbed == 1))
note("rows_not_accepted", sum(wb$is_courier_grabbed == 0))
per_order <- wb[, .(n_rows = .N, n_grabbed = sum(is_courier_grabbed == 1)), by = order_id]
cat("  Rows per order:\n"); print(per_order[, .N, by = n_rows][order(n_rows)])
cat("  Accepted rows per order:\n"); print(per_order[, .N, by = n_grabbed][order(n_grabbed)])
note("orders_with_no_accepted_row", per_order[n_grabbed == 0, .N])
note("orders_with_2plus_accepted_rows", per_order[n_grabbed >= 2, .N])

# --- 4. Missing timestamps among accepted rows -------------------------------
g <- wb[is_courier_grabbed == 1]
time_cols <- c("platform_order_time", "order_push_time", "dispatch_time", "grab_time",
               "fetch_time", "arrive_time", "estimate_arrived_time", "estimate_meal_prepare_time")
section("Accepted rows: zero (missing) timestamps")
for (v in time_cols) note(paste0("zero_", v), sum(g[[v]] == 0))
note("zero_grab_lat_or_lng", sum(g$grab_lat == 0 | g$grab_lng == 0))

# --- 5. Date range (China time, UTC+8) ----------------------------------------
section("Date range")
to_cst <- function(t) as.POSIXct(t, origin = "1970-01-01", tz = "Asia/Shanghai")
cat("  platform_order_time:", format(to_cst(min(g$platform_order_time[g$platform_order_time > 0]))),
    "to", format(to_cst(max(g$platform_order_time))), "\n")
cat("  Rows per dt (raw date column):\n"); print(wb[, .N, by = dt][order(dt)])
cat("  is_weekend by dt:\n"); print(wb[, .(share_weekend = mean(is_weekend)), by = dt][order(dt)])

# --- 6. Timestamp order (accepted rows with all times present) ----------------
section("Timestamp order: number of accepted rows violating each step")
ok <- g[platform_order_time > 0 & grab_time > 0 & fetch_time > 0 & arrive_time > 0]
steps <- list(
  "order placed > accepted"   = ok$platform_order_time > ok$grab_time,
  "dispatched > accepted"     = ok$dispatch_time > ok$grab_time,
  "accepted > picked up"      = ok$grab_time > ok$fetch_time,
  "picked up > delivered"     = ok$fetch_time > ok$arrive_time,
  "promised < order placed"   = ok$estimate_arrived_time < ok$platform_order_time
)
for (s in names(steps)) note(s, sum(steps[[s]]))

# --- 7. Pre-booked orders and lateness (raw, before cleaning) -----------------
section("Pre-booked orders and raw outcomes")
note("accepted_prebook_rows", sum(g$is_prebook == 1))
ok[, duration_min := (arrive_time - platform_order_time) / 60]
ok[, late := as.integer(arrive_time > estimate_arrived_time)]
cat("  Raw late rate (on-demand, accepted):", round(100 * ok[is_prebook == 0, mean(late)], 1), "%\n")
cat("  Delivery duration, minutes (on-demand):\n"); print(summary(ok[is_prebook == 0, duration_min]))

# --- 8. Courier wave file -----------------------------------------------------
section("Courier wave file")
note("wave_rows", nrow(wv))
note("wave_unique_couriers", uniqueN(wv$courier_id))
wv[, n_orders := lengths(regmatches(order_ids, gregexpr("[0-9]+", order_ids)))]
cat("  Orders per wave:\n"); print(wv[, .N, by = .(n_orders = pmin(n_orders, 6))][order(n_orders)])
wave_orders <- unique(as.integer(unlist(regmatches(wv$order_ids, gregexpr("[0-9]+", wv$order_ids)))))
note("orders_listed_in_waves", length(wave_orders))
note("accepted_orders_found_in_waves", sum(unique(g$order_id) %in% wave_orders))
note("accepted_orders_not_in_any_wave", sum(!unique(g$order_id) %in% wave_orders))
note("zero_wave_start_time", sum(wv$wave_start_time == 0))
note("wave_end_before_start", sum(wv$wave_end_time < wv$wave_start_time))

fwrite(data.table(check = names(checks), value = unlist(checks)), "output/tables/raw_checks.csv")
sink()
