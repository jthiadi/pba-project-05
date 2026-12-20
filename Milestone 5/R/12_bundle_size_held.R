# =============================================================================
# 12_bundle_size_held.R  (Phase 8: bundle size measured as orders carried AT ONCE)
#
# Why: in 03_clean.R a bundle is a chain of overlapping orders. If the courier takes
#   A, then B before A is delivered, delivers A, then takes C, the chain is A-B-C
#   (size 3) although the courier never held more than 2 orders at the same time.
#   So "bundle size" in exchange_by_size.csv counts orders in the chain, not orders
#   carried together. This script repeats the by-size results with the size each
#   order was actually carried at: max_held = the most orders the courier held at
#   once while this order was in hand.
#
# Method: the SAME estimator as 09_bundling.R (bundle_functions.R): solo models,
#   predicted solo outcomes, actual minus predicted. Only the courier saving has to
#   be split from bundles to orders, because one chain mixes orders carried 2, 3 or
#   more at once:
#     courier_share_i = sum over the order's in-hand time of (minutes / orders in hand)
#     saved_i         = predicted solo carry time_i - courier_share_i
#   Within a chain the shares add up exactly to its span (first acceptance -> last
#   delivery), so the average of saved_i over a chain equals the chain saving used in
#   09_bundling.R: the headline numbers do not change (checked below). Customer-side
#   effects (extra wait, extra lateness) are per order already and are unchanged.
#
# Outputs:
#   output/tables/exchange_by_held.csv        estimates by orders carried at once x period
#   output/tables/held_vs_chain.csv           chain size vs orders carried at once
#   output/figures/fig_bundle_size_held.png   by-size results under both size measures
#   output/logs/12_bundle_size_held.txt       full log
# Run from the project root, after R/03_clean.R:  Rscript R/12_bundle_size_held.R
# =============================================================================

suppressPackageStartupMessages({library(data.table); library(fixest); library(ggplot2)})
source("R/bundle_functions.R")
source("R/theme.R")
dir.create("output/tables",  showWarnings = FALSE, recursive = TRUE)
dir.create("output/figures", showWarnings = FALSE, recursive = TRUE)
dir.create("output/logs",    showWarnings = FALSE, recursive = TRUE)
sink("output/logs/12_bundle_size_held.txt", split = TRUE)
setFixest_notes(FALSE)

# --- 1. Share each courier's busy time between the orders in hand ----------------------
# Every acceptance and delivery is a cut point; between two cut points the courier holds
# n orders and each is charged 1/n of that time.
share_minutes <- function(o) {
  ev <- rbind(o[, .(courier_id, t = grab_time,   dn =  1L)],
              o[, .(courier_id, t = arrive_time, dn = -1L)])
  ev <- ev[, .(dn = sum(dn)), by = .(courier_id, t)]
  setorder(ev, courier_id, t)
  ev[, n := cumsum(dn), by = courier_id]
  ev[, t_next := shift(t, -1L), by = courier_id]
  seg <- ev[n > 0 & !is.na(t_next), .(courier_id, s = t, len = (t_next - t) / 60, n)]
  seg[o, on = .(courier_id, s >= grab_time, s < arrive_time),
      .(order_id = i.order_id, len = x.len, n = x.n), allow.cartesian = TRUE, nomatch = 0L
     ][, .(courier_share = sum(len / n), max_held = max(n)), by = order_id]
}

cat("==== Check 1: toy example (A 0-25, B 10-40, C 30-60 minutes) ====\n")
toy <- share_minutes(data.table(courier_id = 1L, order_id = 1:3,
                                grab_time = c(0, 10, 30) * 60, arrive_time = c(25, 40, 60) * 60))
print(toy)
stopifnot(isTRUE(all.equal(toy$courier_share, c(17.5, 17.5, 25))), all(toy$max_held == 2))
cat("Shares 17.5 / 17.5 / 25 (sum 60 = busy time); chain size 3, but at most 2 held at once: OK\n")

d_all <- readRDS("data/processed/orders_clean.rds")    # all valid orders: pre-booked ones also use courier time
sh <- share_minutes(d_all[, .(courier_id, order_id, grab_time, arrive_time)])
d_all <- merge(d_all, sh, by = "order_id")

cat("\n==== Check 2: within every chain, shares add up to its span ====\n")
chk <- d_all[, .(share_sum = sum(courier_share), span = (bundle_end[1] - bundle_start[1]) / 60),
             by = .(courier_id, bundle_id)]
gap <- chk[, max(abs(share_sum - span))]
cat(sprintf("Chains: %s | largest gap: %.1e min\n", format(nrow(chk), big.mark = ","), gap))
stopifnot(gap < 1e-6)
cat("Solo orders: share = own carry time, max_held = 1: ",
    d_all[bundle_size == 1, all(max_held == 1) && max(abs(courier_share - carry_min)) < 1e-6], "\n")

# --- 2. Chain size vs orders carried at once ---------------------------------------------
d <- prepare_bundle_data(d_all[in_sample == TRUE])
d[, held_grp := factor(fcase(max_held == 1, "1", max_held == 2, "2", max_held == 3, "3",
                             max_held == 4, "4", default = "5+"), levels = c("1", "2", "3", "4", "5+"))]
cat("\n==== Chain size vs most orders held at once (bundled orders) ====\n")
hv <- d[bundled == 1, .(orders = .N, mean_held = mean(max_held),
                        share_held_1_2 = mean(max_held <= 2), share_held_3 = mean(max_held == 3),
                        share_held_4plus = mean(max_held >= 4),
                        share_chain_larger = mean(bundle_size > max_held)), keyby = size_grp]
print(hv, digits = 3)
cat(sprintf("Bundled orders whose chain is larger than the most held at once: %.1f%%\n",
            100 * d[bundled == 1, mean(bundle_size > max_held)]))
fwrite(hv, "output/tables/held_vs_chain.csv")
cat("\nOrders by orders-held-at-once and period:\n")
print(dcast(d[, .N, by = .(period, held_grp)], held_grp ~ period, value.var = "N"))

# --- 3. Same estimator, size = orders carried at once -----------------------------------
b <- order_effects(d)                         # his estimator, unchanged
b[, saved_i := y0_carry - courier_share]       # this order's courier saving

cat("\n==== Check 3: headline unchanged ====\n")
# Over every complete chain, the mean of saved_i equals the chain saving of 09_bundling.R
full <- b[, .(n = .N, size = bundle_size[1], m_i = mean(saved_i), m_chain = saved_per_order[1]),
          by = .(courier_id, bundle_id)][n == size]
cat(sprintf("Complete chains: %s | largest gap between the two savings: %.1e min\n",
            format(nrow(full), big.mark = ","), full[, max(abs(m_i - m_chain))]))
stopifnot(full[, max(abs(m_i - m_chain))] < 1e-6)
cmp <- rbind(b[, .(period = "All", saved_chain = mean(saved_per_order), saved_order = mean(saved_i))],
             b[, .(saved_chain = mean(saved_per_order), saved_order = mean(saved_i)), keyby = period])
print(cmp, digits = 4)
cat("Overall: identical. By period: slightly different, because",
    b[, sum(uniqueN(period) > 1), by = .(courier_id, bundle_id)][, sum(V1)],
    "chains run across the peak boundary;\nthe per-order split credits each order's saving to its own period.\n")

summ <- function(x) x[, .(orders = .N, saved_min = mean(saved_i), extra_wait_min = mean(extra_wait),
                          extra_late_pp = mean(extra_late), rate = mean(extra_wait) / mean(saved_i))]
by_held <- rbind(b[, summ(.SD), keyby = .(period, held_grp)],
                 cbind(period = "All", b[, summ(.SD), keyby = held_grp]))
cat("\n==== Estimates by orders carried at once ====\n")
print(by_held, digits = 3)
fwrite(by_held, "output/tables/exchange_by_held.csv")

by_chain <- fread("output/tables/exchange_by_size.csv")
cat("\n==== For comparison: by chain size (09_bundling.R) ====\n")
print(by_chain, digits = 3)

# --- 4. Figure: by-size results under both measures --------------------------------------
fig_d <- rbind(
  by_chain[period != "All", .(measure = "Orders in the chain (09_bundling.R)", period, size = size_grp,
                              saved_min, extra_wait_min)],
  by_held[period != "All", .(measure = "Orders carried at once (this script)", period, size = as.character(held_grp),
                             saved_min, extra_wait_min)])
fig_d <- melt(fig_d, id.vars = c("measure", "period", "size"), variable.name = "side", value.name = "minutes")
fig_d[, side := factor(side, levels = c("saved_min", "extra_wait_min"),
                       labels = c("Courier minutes saved per order", "Extra customer minutes per order"))]
fig_d[, size := factor(size, levels = c("2", "3", "4", "5+", "4-6", "7+"))]
fig_d[, period := factor(period, levels = c("Off-peak", "Peak"))]
fig_d[, measure := factor(measure, levels = c("Orders carried at once (this script)", "Orders in the chain (09_bundling.R)"))]

fig <- ggplot(fig_d, aes(size, minutes, color = period, shape = period,
                         group = interaction(period, measure), linetype = measure)) +
  geom_line(linewidth = .8) + geom_point(size = 2.8) +
  geom_text(aes(label = sprintf("%.1f", minutes), vjust = ifelse(period == "Peak", -.9, 1.9)),
            family = font_family, size = 3.1, show.legend = FALSE) +
  facet_grid(side ~ measure, scales = "free_x", space = "free_x") +
  scale_color_manual(values = period_colours) +
  scale_shape_manual(values = c("Off-peak" = 16, "Peak" = 17)) +
  scale_linetype_manual(values = c(1, 2), guide = "none") +
  scale_y_continuous(limits = c(0, NA), expand = expansion(mult = c(.05, .15))) +
  labs(title = "Bundle size measured as orders carried at once",
       subtitle = paste0("Same estimator as the main analysis. Left: size = most orders the courier held at the same time.\n",
                         "Right: size = orders in the chain of overlapping orders (main analysis)."),
       x = "Bundle size", y = "Minutes per bundled order",
       caption = paste("Point estimates. Overall averages are identical under both measures; only the split by size changes.",
                       "Chains of 7+ orders were carried at most about 4 at a time on average.", sep = "\n")) +
  theme(panel.grid.major.y = element_line(color = "grey90"), strip.text.y = element_text(size = 10))
save_fig(fig, "fig_bundle_size_held", width = 10, height = 7)
cat("\nSaved output/figures/fig_bundle_size_held.png\n")
sink()
