# =============================================================================
# theme.R
# Shared colours and ggplot2 theme for every figure, so the article looks
# consistent. Adapted from Milestone 3 (scripts/02_plot_figures.R).
# Use with:  source("R/theme.R")
# =============================================================================

suppressPackageStartupMessages(library(ggplot2))

# Same palette as the web page (web/index.html), taken from the One More Order logo
col_offpeak <- "#2F67C9"   # blue       - off-peak / on time
col_peak    <- "#FE5D33"   # red-orange - peak / late (logo clock hand)
col_ink     <- "#1E252F"   # navy       - text, and the courier side of the trade (logo outline)
col_yellow  <- "#FFD100"   # logo yellow - highlights only, never text
col_yellow_soft <- "#FFF4C2"   # pale yellow - highlighted bands (peak windows)
col_muted   <- "#59626E"   # secondary text, reference lines
col_grid    <- "#E6E9ED"   # gridlines (the web page's road grey)
period_colours <- c("Off-peak" = col_offpeak, "Peak" = col_peak)

# Segoe UI, the web page's font; fall back to the generic sans-serif font if missing
font_family <- if ("Segoe UI" %in% systemfonts::system_fonts()$family) "Segoe UI" else "sans"

theme_project <- function(base_size = 12) {
  theme_minimal(base_size = base_size, base_family = font_family) +
    theme(
      text = element_text(color = col_ink),
      plot.title = element_text(face = "bold", size = base_size + 4),
      plot.subtitle = element_text(size = base_size - 1, color = col_muted, margin = margin(b = 14)),
      plot.title.position = "plot", plot.caption.position = "plot",
      plot.caption = element_text(hjust = 0, size = base_size - 3, color = col_muted, margin = margin(t = 12)),
      panel.grid.minor = element_blank(), panel.grid.major.x = element_blank(),
      panel.grid.major = element_line(color = col_grid),
      axis.title = element_text(size = base_size - 1), axis.text = element_text(color = col_ink),
      plot.margin = margin(12, 18, 12, 12),
      legend.position = "top", legend.title = element_blank(),
      strip.text = element_text(face = "bold", size = base_size)
    )
}
theme_set(theme_project())

# Save a figure at the size used in the article
save_fig <- function(plot, name, width = 9, height = 5) {
  ggsave(file.path("output/figures", paste0(name, ".png")), plot,
         width = width, height = height, dpi = 320, bg = "white")
}
