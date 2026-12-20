# =============================================================================
# 04_descriptives.R  (Phase 3: exploratory analysis)
# Descriptive figures and tables, before any regression.
# Input: data/processed/orders_clean.rds (analysis sample only)
#   summary_by_workload.csv      Table: sample means by workload group
#   fig_workload_by_hour.png     orders per hour of day, split by workload group
#   fig_delay_distribution.png   minutes early/late relative to the promise (from Milestone 3)
#   fig_late_by_workload.png     late rate by workload group, off-peak vs peak (from Milestone 3)
#   fig_bundle_raw.png           raw courier minutes per order and customer wait, by bundle size and period
# Small summary tables behind each figure go to output/tables/.
# Run from the project root:  Rscript R/04_descriptives.R
# =============================================================================

suppressPackageStartupMessages({library(data.table); library(ggplot2)})
source("R/theme.R")
dir.create("output/figures", showWarnings = FALSE, recursive = TRUE)
dir.create("output/tables",  showWarnings = FALSE, recursive = TRUE)

d <- readRDS("data/processed/orders_clean.rds")[in_sample == TRUE]
d[, period := factor(fifelse(peak == 1, "Peak", "Off-peak"), levels = c("Off-peak", "Peak"))]
fmt <- function(x) format(x, big.mark = ",", trim = TRUE)

# --- Table: summary statistics by workload group ---------------------------------------
# Means (and medians where skewed) of outcomes and controls, for each workload group and overall.
summarise_group <- function(x) {
  data.table(
    `Orders`                          = nrow(x),
    `Share of orders (%)`             = 100 * nrow(x) / nrow(d),
    `Couriers`                        = uniqueN(x$courier_id),
    `Late rate (%)`                   = 100 * mean(x$late),
    `Minutes vs promise, median`      = median(x$late_min),
    `Delivery time (min), mean`       = mean(x$duration_min),
    `Delivery time (min), median`     = median(x$duration_min),
    `Promised window (min), mean`     = mean(x$promised_min),
    `Delivery distance (km), mean`    = mean(x$distance_km),
    `Pickup distance (km), mean`      = mean(x$pickup_km),
    `Expected prep time (min), mean`  = mean(x$prep_min, na.rm = TRUE),
    `Accepted at peak (%)`            = 100 * mean(x$peak),
    `Orders in wave, mean`            = mean(x$wave_size)
  )
}
by_grp <- d[, summarise_group(.SD), keyby = workload_grp]
overall <- cbind(workload_grp = "All", summarise_group(d))
summary_tab <- rbind(by_grp[, workload_grp := as.character(workload_grp)], overall)
# Transpose: one row per statistic, one column per workload group
summary_long <- melt(summary_tab, id.vars = "workload_grp", variable.name = "Statistic")
summary_wide <- dcast(summary_long, Statistic ~ workload_grp, value.var = "value")
setcolorder(summary_wide, c("Statistic", "1", "2", "3", "4+", "All"))
fwrite(summary_wide, "output/tables/summary_by_workload.csv")

# --- Fig: when do heavy workloads happen? Orders by hour of day and workload ----------
# Average orders per day accepted in each hour, stacked by workload group.
# The data cover 8 days (Oct 17-24). 62 orders were accepted just after midnight on
# Oct 25, so count days from the date range, not from distinct acceptance dates.
n_days <- 8L
by_hour <- d[, .(orders_per_day = .N / n_days), keyby = .(hour, workload_grp)]
by_hour[, share := orders_per_day / sum(orders_per_day), by = hour]
fwrite(by_hour, "output/tables/workload_by_hour.csv")

workload_colours <- c("1" = "#FFF0B3", "2" = col_yellow, "3" = "#D9A400", "4+" = "#8A6500")   # pale yellow to dark amber
# Peak windows 10:45-13:00 and 17:00-19:00. Each bar spans its hour from h - 0.5 to h + 0.5,
# so 10:45 sits at x = 10.25, 13:00 at 12.5, 17:00 at 16.5 and 19:00 at 18.5.
peak_windows <- data.table(xmin = c(10.25, 16.5), xmax = c(12.5, 18.5))
p_hour <- ggplot(by_hour, aes(hour, orders_per_day, fill = workload_grp)) +
  geom_rect(data = peak_windows, aes(xmin = xmin, xmax = xmax, ymin = -Inf, ymax = Inf),
            inherit.aes = FALSE, fill = col_grid) +   # grey band (yellow is used by the bars)
  annotate("text", x = c(11.375, 17.5), y = max(by_hour[, sum(orders_per_day), by = hour]$V1) * 1.04,
           label = "Peak", family = font_family, color = col_ink, fontface = "bold", size = 4) +
  geom_col(width = .85, color = "white", linewidth = .25) +
  scale_fill_manual(values = workload_colours, name = "Orders in hand at acceptance") +
  scale_x_continuous(breaks = seq(0, 23, 2), labels = sprintf("%02d:00", seq(0, 23, 2)),
                     expand = expansion(add = .4)) +
  scale_y_continuous(labels = scales::label_comma(), expand = expansion(mult = c(0, .08))) +
  labs(title = "Heavy workloads are concentrated in the meal peaks",
       subtitle = sprintf("Average orders accepted per day, by hour and courier workload | %s on-demand orders, %d days",
                          fmt(nrow(d)), n_days),
       x = "Hour of acceptance (China time)", y = "Orders per day",
       caption = "Shaded: peak windows 10:45-13:00 and 17:00-19:00 (Meituan data paper). Workload counts orders in hand, including the new one.") +
  theme(legend.title = element_text(size = 11), panel.grid.major.y = element_line(color = col_grid)) +
  guides(fill = guide_legend(title.position = "left", nrow = 1))
save_fig(p_hour, "fig_workload_by_hour", height = 5)

# --- Fig: delivery timing relative to the promise -----------------------------------
# Five-minute bins; the end bars pool everything below -30 and above +30 minutes.
breaks <- c(-Inf, seq(-30, 30, 5), Inf)
d[, bin := cut(late_min, breaks, right = TRUE)]   # (lower, upper]: 0 counts as on time
bins <- d[, .(n_orders = .N), keyby = bin]
bins[, `:=`(lower_min = head(breaks, -1)[as.integer(bin)], upper_min = tail(breaks, -1)[as.integer(bin)])]
bins[, share := n_orders / sum(n_orders)]
bins[, `:=`(xmin = pmax(-35, lower_min), xmax = pmin(35, upper_min),
            timing = fifelse(upper_min <= 0, "On time or early", "Late"))]
fwrite(bins[, .(lower_min, upper_min, n_orders, share)], "output/tables/delay_distribution.csv")

delay_stats <- d[, .(late_rate = mean(late), median_min = median(late_min),
                     p25 = quantile(late_min, .25), p75 = quantile(late_min, .75),
                     p95 = quantile(late_min, .95), over_15 = sum(late_min > 15))]
fwrite(delay_stats, "output/tables/delay_stats.csv")

p_delay <- ggplot(bins) +
  geom_rect(aes(xmin = xmin, xmax = xmax, ymin = 0, ymax = share, fill = timing),
            color = col_ink, linewidth = .3) +
  geom_vline(xintercept = 0, linewidth = .6, linetype = "dashed", color = col_ink) +
  scale_fill_manual(values = c("On time or early" = col_yellow, "Late" = col_peak),
                    breaks = c("On time or early", "Late")) +
  scale_x_continuous(breaks = c(-32.5, -20, -10, 0, 10, 20, 32.5),
                     labels = c("< -30", "-20", "-10", "0", "10", "20", "> 30"), expand = c(.01, 0)) +
  scale_y_continuous(labels = scales::label_percent(accuracy = 1), expand = expansion(mult = c(0, .08))) +
  labs(title = "Most deliveries arrive early, but a late tail remains",
       subtitle = sprintf("%s completed on-demand orders | %.1f%% arrive after the promised time",
                          fmt(nrow(d)), 100 * delay_stats$late_rate),
       x = "Actual minus promised arrival (minutes)", y = "Share of orders",
       caption = paste("Five-minute bins; the end bars pool all values below -30 and above +30 minutes.",
                       "Negative = early, positive = late.", sep = "\n"))
save_fig(p_delay, "fig_delay_distribution", height = 4.7)

# --- Fig: late rate by workload and period ------------------------------------------
groups <- d[, .(n_orders = .N, n_late = sum(late), late_rate = mean(late),
                mean_duration_min = mean(duration_min)), keyby = .(period, workload_grp)]
# 95% confidence interval for each proportion (normal approximation; n is large)
groups[, se := sqrt(late_rate * (1 - late_rate) / n_orders)]
groups[, `:=`(ci_low = late_rate - 1.96 * se, ci_high = late_rate + 1.96 * se)]
fwrite(groups, "output/tables/late_by_workload_period.csv")

groups[, label := sprintf("%.1f%%\nn = %s", 100 * late_rate, fmt(n_orders))]
p_late <- ggplot(groups, aes(workload_grp, late_rate, color = period, shape = period)) +
  geom_errorbar(aes(ymin = ci_low, ymax = ci_high), width = .12) +
  geom_point(size = 3.5) +
  geom_text(aes(label = label), color = col_ink, family = font_family,
            vjust = -.7, lineheight = 1.05, size = 3.6, show.legend = FALSE) +
  facet_wrap(~period, nrow = 1) +
  scale_color_manual(values = period_colours) +
  scale_shape_manual(values = c("Off-peak" = 16, "Peak" = 17)) +
  scale_y_continuous(labels = scales::label_percent(accuracy = 1),
                     limits = c(0, max(groups$late_rate) + .065), breaks = scales::breaks_width(.05),
                     expand = expansion(mult = c(.01, 0))) +
  scale_x_discrete(expand = expansion(add = .55)) +
  labs(title = "Late-delivery rates rise with courier workload",
       subtitle = "Unadjusted share of orders delivered late | labels show rate and number of orders",
       x = "Orders in hand when the courier accepted this one (including it)",
       y = "Late-delivery rate",
       caption = paste("Peak: accepted 10:45-13:00 or 17:00-19:00 China time (UTC+8), as in Meituan's data paper. Bars: 95% confidence intervals.",
                       "Descriptive comparison, before controlling for distance, area, time or courier.", sep = "\n")) +
  theme(legend.position = "none", panel.spacing.x = grid::unit(18, "pt"))
save_fig(p_late, "fig_late_by_workload", height = 5.1)

# --- Fig: the raw trade-off behind the causal question -----------------------------------
# For each bundle size (1 = solo) and period, two raw averages:
#   customer wait   : minutes from order placed to delivered
#   courier minutes : for a bundle, minutes from its first acceptance to its last delivery,
#                     divided by its orders; for a solo order, acceptance to delivery.
# Bundles containing a pre-booked order are left out of the courier side (their time is
# shared with an order outside the sample). No controls: model-free evidence only.
d[, size_grp := factor(fcase(bundle_size == 1, "Solo", bundle_size == 2, "2", bundle_size == 3, "3",
                             bundle_size <= 6, "4-6", default = "7+"),
                       levels = c("Solo", "2", "3", "4-6", "7+"))]
d[, courier_min_per_order := fifelse(bundle_prebook == 0,
                                     (bundle_end - bundle_start) / 60 / bundle_size, NA_real_)]
mean_ci <- function(x) {
  x <- x[!is.na(x)]
  m <- mean(x); se <- sd(x) / sqrt(length(x))
  list(mean = m, ci_low = m - 1.96 * se, ci_high = m + 1.96 * se, n_orders = length(x))
}
raw <- rbind(
  d[, c(measure = "Customer wait (minutes)", mean_ci(duration_min)), keyby = .(period, size_grp)],
  d[, c(measure = "Courier minutes per order", mean_ci(courier_min_per_order)), keyby = .(period, size_grp)])
raw[, measure := factor(measure, levels = c("Courier minutes per order", "Customer wait (minutes)"))]
fwrite(raw, "output/tables/bundle_raw.csv")

p_bundle <- ggplot(raw, aes(size_grp, mean, color = period, shape = period, group = period)) +
  geom_line(linewidth = .7) +
  geom_errorbar(aes(ymin = ci_low, ymax = ci_high), width = .1) +
  geom_point(size = 3) +
  facet_wrap(~measure, nrow = 1, scales = "free_y") +
  scale_color_manual(values = period_colours) +
  scale_shape_manual(values = c("Off-peak" = 16, "Peak" = 17)) +
  labs(title = "Bigger bundles use less courier time per order, but customers wait longer",
       subtitle = "Raw averages by number of orders in the courier's bundle | completed on-demand orders",
       x = "Orders in the bundle (Solo = carried alone)", y = "Minutes",
       caption = paste("Courier minutes per order: first acceptance to last delivery of the bundle, divided by its orders",
                       "(bundles with a pre-booked order left out). Customer wait: order placed to delivered.",
                       "No controls: peak and bundled orders also differ in distance, area and courier. Bars: 95% confidence intervals.",
                       sep = "\n")) +
  theme(panel.grid.major.y = element_line(color = col_grid))
save_fig(p_bundle, "fig_bundle_raw", height = 5.2)
print(raw, digits = 3)

cat("Saved figures:\n"); print(list.files("output/figures", pattern = "png$"))
print(groups[, .(period, workload_grp, n_orders, late_rate = round(late_rate, 4))])
print(delay_stats)
