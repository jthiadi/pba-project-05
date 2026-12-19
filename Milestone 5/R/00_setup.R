# =============================================================================
# 00_setup.R
# Installs the R packages the project needs (only the missing ones) and
# prints the versions used, for the reproducibility section.
# Run from the project root:  Rscript R/00_setup.R
# =============================================================================

pkgs <- c(
  "data.table",    # fast loading and cleaning
  "fixest",        # regressions with fixed effects, clustered SEs
  "ggplot2",       # figures
  "scales",        # axis labels for figures
  "modelsummary",  # regression tables
  "knitr",         # tables in the article
  "rmarkdown"      # needed by Quarto to run R chunks
)

missing <- pkgs[!pkgs %in% rownames(installed.packages())]
if (length(missing) > 0) {
  message("Installing: ", paste(missing, collapse = ", "))
  install.packages(missing, repos = "https://cloud.r-project.org")
} else {
  message("All packages already installed.")
}

cat("\nR version:", R.version.string, "\n")
for (p in pkgs) cat(sprintf("  %-13s %s\n", p, as.character(packageVersion(p))))
