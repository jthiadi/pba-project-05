# =============================================================================
# DATA PREP
# Builds the order-level analysis file from the raw Meituan INFORMS TSL data.
# Output: data/processed/orders_clean.csv 
# =============================================================================

suppressPackageStartupMessages({library(data.table)})

raw_dir  <- "data/raw"
proc_dir <- "data/processed"
dir.create(raw_dir,  showWarnings = FALSE, recursive = TRUE)
dir.create(proc_dir, showWarnings = FALSE, recursive = TRUE)

# === 0. Raw files download ===  
base_url <- "https://raw.githubusercontent.com/meituan/Meituan-INFORMS-TSL-Research-Challenge/main/"
raw_files <- c("all_waybill_info_meituan_0322.csv.zip",
               "courier_wave_info_meituan.csv")
for (f in raw_files) {
  dest <- file.path(raw_dir, f)
  if (!file.exists(dest)) {
    message("Downloading ", f, " ...")
    options(timeout = max(600, getOption("timeout")))
    download.file(paste0(base_url, f), dest, mode = "wb")
  }
}


# === 1. Read waybill ===  
# (one row = one waybill = one dispatch record of an order)
zip_path <- file.path(raw_dir, "all_waybill_info_meituan_0322.csv.zip")
csv_name <- "all_waybill_info_meituan_0322.csv"
con <- unz(zip_path, csv_name)
w <- fread(text = readLines(con), showProgress = FALSE)  # ~120 MB, fits in memory
close(con)
if ("V1" %in% names(w)) w[, V1 := NULL]                  # pandas index column

log <- list()
log$raw_rows   <- nrow(w)
log$raw_orders <- uniqueN(w$order_id)

# ===================================================================
# 2. Keep orders a courier actually accepted.
#    Rows with is_courier_grabbed == 0 are dispatch attempts nobody accepted;
#    their grab/fetch/arrive timestamps are stored as 0 (not real times).
#    After this filter each order_id appears exactly once.
# ===================================================================
d <- w[is_courier_grabbed == 1]
stopifnot(!anyDuplicated(d$order_id))
log$grabbed_orders <- nrow(d)

# Treat 0 timestamps as missing and drop orders with invalid time ordering
tcols <- c("platform_order_time", "grab_time", "fetch_time",
           "arrive_time", "estimate_arrived_time")
for (tc in tcols) set(d, which(d[[tc]] == 0), tc, NA)
d <- d[complete.cases(d[, ..tcols])]
d <- d[grab_time >= platform_order_time & arrive_time > grab_time]
log$valid_time_orders <- nrow(d)

# ===================================================================
# 3. Workload at acceptance (main X): the courier's orders accepted but not yet
#    delivered when this order is accepted, counting this order itself.
#    Uses all valid orders (incl. pre-booked), so every order being carried counts.
# ===================================================================
d[, workload := {
  started  <- findInterval(grab_time, sort(grab_time))     # grab_j  <= g_i
  finished <- findInterval(grab_time, sort(arrive_time))   # arrive_j <= g_i
  as.integer(started - finished)
}, by = courier_id]
stopifnot(all(d$workload >= 1))

d[, workload_grp := factor(pmin(workload, 4L), levels = 1:4,
                           labels = c("1", "2", "3", "4+"))]


# === 4. Alternative workload: number of orders in the courier's delivery wave ===
wave <- fread(file.path(raw_dir, "courier_wave_info_meituan.csv"), showProgress = FALSE)
wave[, ids := lapply(strsplit(gsub("\\[|\\]|\\s", "", order_ids), ","), as.integer)]
wave[, wave_size := lengths(ids)]
wave_long <- wave[, .(order_id = unlist(ids)), by = .(dt, courier_id, wave_id, wave_size,
                                                     wave_start_time, wave_end_time)]
wave_long <- unique(wave_long, by = "order_id")
d <- merge(d, wave_long[, .(order_id, wave_id, wave_size, wave_start_time, wave_end_time)],
           by = "order_id", all.x = TRUE)


# === 5. Outcomes and controls ===
# Delivery duration (minutes): order placed -> delivered
d[, duration_min := (arrive_time - platform_order_time) / 60]
# Late delivery: delivered after the time promised to the customer
d[, late := as.integer(arrive_time > estimate_arrived_time)]

# Minutes late relative to the promise (negative = early); Milestone 3, Figure 1
d[, late_min := (arrive_time - estimate_arrived_time) / 60]

# Local (China, UTC+8) time of ACCEPTANCE -- the moment workload is measured.
# Same convention as Milestone 3, Figure 2.
d[, accept_time_local := as.POSIXct(grab_time, origin = "1970-01-01", tz = "Asia/Shanghai")]
d[, hour := as.integer(format(accept_time_local, "%H"))]
d[, day  := as.integer(format(accept_time_local, "%Y%m%d"))]

# Peak = 11:00-14:00 and 17:00-20:00 local acceptance time (Milestone 3 definition)
d[, peak := as.integer(hour %in% c(11, 12, 13, 17, 18, 19))]

# Wave start rebuilt from the earliest acceptance in the wave: the dataset's
# supplementary clarification (Oct 2024, sec. 2.2) flags errors in wave_start_time.
d[!is.na(wave_id), wave_start_rebuilt := min(grab_time), by = .(courier_id, wave_id)]

# Straight-line restaurant -> customer distance (km); coordinates are deg * 1e6
haversine_km <- function(lat1, lng1, lat2, lng2) {
  rad <- pi / 180
  dlat <- (lat2 - lat1) * rad
  dlng <- (lng2 - lng1) * rad
  a <- sin(dlat / 2)^2 + cos(lat1 * rad) * cos(lat2 * rad) * sin(dlng / 2)^2
  6371 * 2 * asin(pmin(1, sqrt(a)))
}
d[, distance_km := haversine_km(sender_lat / 1e6, sender_lng / 1e6,
                                recipient_lat / 1e6, recipient_lng / 1e6)]

# Promised delivery window (minutes) -- what the platform quoted the customer
d[, promised_min := (estimate_arrived_time - platform_order_time) / 60]

# === 6. Analysis-sample restrictions ===
# Same sample as Milestone 3: completed on-demand (non-pre-booked) orders.
# Extreme timestamps are kept; trimming them is a sensitivity check
# (flag `extreme` = duration > 180 min or distance > 15 km).
d[, in_sample := is_prebook == 0]
d[, extreme := duration_min > 180 | distance_km > 15]
log$prebook_dropped  <- d[is_prebook == 1, .N]
log$analysis_sample  <- d[in_sample == TRUE, .N]
log$analysis_couriers <- d[in_sample == TRUE, uniqueN(courier_id)]

keep <- c("order_id", "courier_id", "da_id", "poi_id", "day", "hour", "peak", "is_weekend",
          "platform_order_time", "grab_time", "fetch_time", "arrive_time",
          "estimate_arrived_time", "workload", "workload_grp", "wave_id", "wave_size",
          "wave_start_time", "wave_start_rebuilt", "wave_end_time", "duration_min",
          "late", "late_min", "promised_min", "distance_km", "is_prebook", "extreme",
          "in_sample")
d <- d[, ..keep]
setorder(d, courier_id, grab_time)

fwrite(d, file.path(proc_dir, "orders_clean.csv"))

# Data-quality log
log_dt <- data.table(step = names(log), n = unlist(log))
fwrite(log_dt, file.path(proc_dir, "data_quality_log.csv"))
print(log_dt)
cat("\nWorkload groups in analysis sample:\n")
print(d[in_sample == TRUE, .(orders = .N, late_rate = round(mean(late), 3),
                             mean_duration = round(mean(duration_min), 1)),
        by = .(peak, workload_grp)][order(peak, workload_grp)])
