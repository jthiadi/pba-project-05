# =============================================================================
# 01_download.R
# Downloads the raw Meituan INFORMS TSL Research Challenge data into data/raw/
# (skips any file that is already there), then checks every file's MD5 checksum.
# The download is pinned to one commit of the Meituan repository, so the data
# cannot change under us if the source is updated (approach from Milestone 3).
# Source: https://github.com/meituan/Meituan-INFORMS-TSL-Research-Challenge
# Data terms: CC BY-NC 4.0; redistribution is restricted, so raw files are not committed.
# Run from the project root:  Rscript R/01_download.R
# =============================================================================

raw_dir       <- "data/raw"
source_commit <- "1f9b4288cee5a78d1e5da007fc306bbaa662fc6d"   # latest commit as of Dec 2026
base_url <- paste0("https://raw.githubusercontent.com/meituan/",
                   "Meituan-INFORMS-TSL-Research-Challenge/", source_commit, "/")
dir.create(raw_dir, showWarnings = FALSE, recursive = TRUE)
options(timeout = max(1200, getOption("timeout")))

# Expected MD5 checksums of the files as used in the analysis
expected_md5 <- c(
  "all_waybill_info_meituan_0322.csv.zip" = "eb647d2297ae6818ef05fb3ad71ab12f",  # zip as published
  "all_waybill_info_meituan_0322.csv"     = "2ec71ba7efe1467815c139c7cc5af03a",  # CSV inside the zip
  "courier_wave_info_meituan.csv"         = "da23c188d094f75acd15ee36c897f0ec",
  "dispatch_rider_meituan.csv"            = "3d719442ee71cdabb38dcc6cf0db6412"   # used only for the workload check
)
md5_ok <- function(path) unname(tools::md5sum(path)) == expected_md5[[basename(path)]]

# --- 1. Order (waybill) file: published as a zip --------------------------------
waybill_csv <- file.path(raw_dir, "all_waybill_info_meituan_0322.csv")
if (!file.exists(waybill_csv)) {
  zip_path <- file.path(raw_dir, "all_waybill_info_meituan_0322.csv.zip")
  message("Downloading waybill file (39 MB zip) ...")
  download.file(paste0(base_url, basename(zip_path)), zip_path, mode = "wb")
  if (!md5_ok(zip_path)) stop("Zip checksum mismatch: delete ", zip_path, " and run again.")
  # The zip also contains a __MACOSX folder; extract only the CSV
  unzip(zip_path, files = basename(waybill_csv), exdir = raw_dir)
  file.remove(zip_path)
}

# --- 2. Courier wave file and dispatch snapshot file ------------------------------
for (f in c("courier_wave_info_meituan.csv", "dispatch_rider_meituan.csv")) {
  dest <- file.path(raw_dir, f)
  if (!file.exists(dest)) {
    message("Downloading ", f, " ...")
    download.file(paste0(base_url, f), dest, mode = "wb")
  }
}

# --- 3. Check every file ---------------------------------------------------------
for (f in c("all_waybill_info_meituan_0322.csv", "courier_wave_info_meituan.csv",
            "dispatch_rider_meituan.csv")) {
  path <- file.path(raw_dir, f)
  if (!md5_ok(path)) stop("Checksum mismatch for ", f, ": delete it and run again.")
  cat(sprintf("%-40s %6.1f MB  MD5 ok\n", f, file.size(path) / 1e6))
}
