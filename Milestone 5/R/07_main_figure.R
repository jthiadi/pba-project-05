# =============================================================================
# 07_main_figure.R  (Phase 5: the figure that answers the research question)
# Coefficient plot: extra late-delivery risk (percentage points) at workloads
# 2, 3 and 4+, compared with carrying one order, for off-peak and peak orders,
# with courier-cluster bootstrap 95% CIs. Reads output/tables/bootstrap_ci.csv
# (falls back to bootstrap_ci_test.csv if the full run has not been done).
# Output: output/figures/fig_main_effects.png
# Run from the project root:  Rscript R/07_main_figure.R
# =============================================================================

suppressPackageStartupMessages({library(data.table); library(ggplot2)})
source("R/theme.R")

f <- "output/tables/bootstrap_ci.csv"
if (!file.exists(f)) { f <- "output/tables/bootstrap_ci_test.csv"; warning("Using TEST bootstrap results") }
ci <- fread(f)
B <- ci$B[1]

ci[, c("sample", "workload") := tstrsplit(term, ":workload_", fixed = TRUE)]
p <- ci[sample %in% c("offpeak", "peak")]
p[, period := factor(fifelse(sample == "peak", "Peak", "Off-peak"), levels = c("Off-peak", "Peak"))]
p[, workload := factor(workload, levels = c("2", "3", "4+"),
                       labels = c("2 orders", "3 orders", "4+ orders"))]
baseline <- fread("output/tables/peak_coefs.csv")[term == "workload_2", .(model, baseline_late)]
gap4 <- ci[term == "gap:workload_4+"]

dodge <- position_dodge(width = .45)
fig <- ggplot(p, aes(workload, estimate, color = period, shape = period)) +
  geom_hline(yintercept = 0, color = col_muted, linewidth = .4) +
  geom_errorbar(aes(ymin = ci_low, ymax = ci_high), width = .15, linewidth = .7, position = dodge) +
  geom_point(size = 3.6, position = dodge) +
  geom_text(aes(label = sprintf("+%.1f", estimate)), position = dodge, hjust = -.45,
            family = font_family, size = 3.9, show.legend = FALSE) +
  scale_color_manual(values = period_colours,
                     labels = c(sprintf("Off-peak (single orders late: %.1f%%)", baseline[model == "Off-peak", baseline_late]),
                                sprintf("Peak (single orders late: %.1f%%)", baseline[model == "Peak", baseline_late]))) +
  scale_shape_manual(values = c("Off-peak" = 16, "Peak" = 17),
                     labels = c(sprintf("Off-peak (single orders late: %.1f%%)", baseline[model == "Off-peak", baseline_late]),
                                sprintf("Peak (single orders late: %.1f%%)", baseline[model == "Peak", baseline_late]))) +
  scale_y_continuous(labels = function(x) paste0("+", x, " pp"), limits = c(0, NA),
                     breaks = scales::breaks_width(2), expand = expansion(mult = c(0, .06))) +
  labs(title = "Each extra order raises the risk of a late delivery, but less at peak hours",
       subtitle = paste0("Change in the probability of late delivery compared with carrying one order,\n",
                         "comparing orders of the same courier, in the same area and hour, over the same distance"),
       x = "Orders in hand when the courier accepted the order (including it)",
       y = "Extra late-delivery risk (percentage points)",
       caption = sprintf(paste("Linear probability model with delivery-area, day x hour and courier fixed effects, run separately by period.",
                               "Bars: 95%% confidence intervals from %s bootstrap resamples of couriers.",
                               "At 4+ orders the peak effect is %.1f points smaller (95%% CI %.1f to %.1f).", sep = "\n"),
                         format(B, big.mark = ","), -gap4$estimate, -gap4$ci_high, -gap4$ci_low)) +
  theme(legend.position = "top", panel.grid.major.y = element_line(color = col_grid))
save_fig(fig, "fig_main_effects", height = 5.6)
cat("Saved output/figures/fig_main_effects.png using", f, "\n")
