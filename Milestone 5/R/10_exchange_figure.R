# =============================================================================
# 10_exchange_figure.R  (Phase 7: the figure that answers the causal question)
# For off-peak and peak bundled orders: courier minutes saved per order and extra
# customer minutes per order, with courier-bootstrap 95% CIs, and the exchange rate
# (customer minutes per courier minute saved) in each panel.
# Reads output/tables/exchange_rate.csv (falls back to exchange_rate_test.csv).
# Output: output/figures/fig_exchange_rate.png
# Run from the project root:  Rscript R/10_exchange_figure.R
# =============================================================================

suppressPackageStartupMessages({library(data.table); library(ggplot2)})
source("R/theme.R")

f <- "output/tables/exchange_rate.csv"
if (!file.exists(f)) { f <- "output/tables/exchange_rate_test.csv"; warning("Using TEST bootstrap results") }
ci <- fread(f)
B <- ci$B[1]

p <- ci[group %in% c("Off-peak", "Peak") & measure %in% c("saved_min", "extra_wait_min")]
p[, period := factor(group, levels = c("Off-peak", "Peak"))]
p[, side := factor(fifelse(measure == "saved_min", "Courier minutes saved", "Extra customer wait (minutes)"),
                   levels = c("Courier minutes saved", "Extra customer wait (minutes)"))]
rate <- ci[group %in% c("Off-peak", "Peak") & measure == "rate"]
rate[, period := factor(group, levels = c("Off-peak", "Peak"))]
rate[, label := sprintf("%.2f customer min per courier min saved\n(95%% CI %.2f to %.2f)", estimate, ci_low, ci_high)]

# As on the web page: courier side in navy, customer side in the period colour
p[, key := fifelse(measure == "saved_min", "Courier", as.character(period))]
side_colours <- c("Courier" = col_yellow, "Off-peak" = col_offpeak, "Peak" = col_peak)   # couriers in Meituan yellow
y_top <- max(p$ci_high, 0) * 1.25

fig <- ggplot(p, aes(side, estimate, fill = key)) +
  geom_hline(yintercept = 0, color = col_muted, linewidth = .4) +
  geom_col(width = .55, color = col_ink, linewidth = .4) +
  geom_errorbar(aes(ymin = ci_low, ymax = ci_high), width = .12, linewidth = .7) +
  geom_text(aes(label = sprintf("%.1f", estimate), y = pmax(ci_high, 0)), vjust = -.6,
            family = font_family, size = 4) +
  geom_label(data = rate, aes(x = 1.5, y = y_top, label = label), inherit.aes = FALSE,   # yellow highlight, as on the web page
             family = font_family, size = 3.7, lineheight = 1.05, vjust = 1, fill = col_ink,
             color = "white", linewidth = 0, label.r = unit(.2, "lines"), label.padding = unit(.4, "lines")) +
  facet_wrap(~period, nrow = 1) +
  scale_fill_manual(values = side_colours) +
  scale_y_continuous(expand = expansion(mult = c(.02, .04)), limits = c(min(0, p$ci_low), y_top)) +
  labs(title = "What bundling buys and what it costs, off-peak vs peak",
       subtitle = paste0("Per bundled order: courier time saved and extra customer wait,\n",
                         "compared with the same orders delivered solo"),
       x = NULL, y = "Minutes per bundled order",
       caption = sprintf(paste(
         "Solo outcomes predicted from solo orders in the same period (distance, preparation time; area, day x hour and courier fixed effects).",
         "Courier time saved = (sum of predicted solo times - actual bundle time) / orders in the bundle.",
         "Bars: 95%% confidence intervals from %s bootstrap resamples of couriers.", sep = "\n"),
         format(B, big.mark = ","))) +
  theme(legend.position = "none", panel.grid.major.y = element_line(color = col_grid))
save_fig(fig, "fig_exchange_rate", height = 5.6)
cat("Saved output/figures/fig_exchange_rate.png using", f, "\n")
