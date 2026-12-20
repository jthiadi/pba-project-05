# Codebook: `data/processed/orders_clean.rds`

Also saved as `data/processed/orders_clean.csv` (same data). Built by `R/03_clean.R` from the Meituan INFORMS TSL Research Challenge data
(<https://github.com/meituan/Meituan-INFORMS-TSL-Research-Challenge>), Oct 17–24, 2022.

**Unit of observation:** one order accepted by a courier, with a valid delivery time.
The file keeps all 568,545 such orders, including pre-booked ones, which are needed to compute workload.
**Use `in_sample == TRUE` for the analysis.** That leaves 546,364 completed on-demand orders from 4,890 couriers.
Step-by-step counts: `data/processed/sample_log.csv`.

All `*_time` variables are Unix seconds. Day and hour use China Standard Time (UTC+8).

| Variable | Type | Definition |
|---|---|---|
| `order_id` | int | Order identifier (unique) |
| `courier_id` | int | Courier who accepted the order |
| `da_id` | int | Delivery area (23 areas) |
| `poi_id` | int | Restaurant |
| `day` | int | Local date of acceptance, YYYYMMDD |
| `hour` | int | Local hour of acceptance (0–23) |
| `day_hour` | int | `day * 100 + hour`, for day × hour fixed effects |
| `minute_of_day` | int | Local minute of acceptance (0–1439) |
| `peak` | 0/1 | **Main peak definition.** 1 if accepted 10:45–12:59 or 17:00–18:59, the on-demand order peaks reported in Meituan's data paper (Wang et al., 2025) |
| `peak_meal` | 0/1 | Alternative (robustness check): 1 if accepted 11:00–13:59 or 17:00–19:59, the meal-time windows used in Milestones 3–4 |
| `is_weekend` | 0/1 | Raw platform flag (Oct 22–23) |
| `is_prebook` | 0/1 | Pre-booked (scheduled) order |
| `in_sample` | logical | Analysis sample: `is_prebook == 0` |
| `extreme` | logical | `duration_min > 180` or `distance_km > 15` (30 sample orders); dropped only in a robustness check |
| `platform_order_time` | int | Customer placed the order |
| `grab_time` | int | Courier accepted the order |
| `fetch_time` | int | Courier picked up the food |
| `arrive_time` | int | Order delivered |
| `estimate_arrived_time` | int | Delivery time promised to the customer |
| **`late`** | 0/1 | **Main outcome.** 1 if `arrive_time > estimate_arrived_time` |
| `late_min` | num | Minutes after (positive) or before (negative) the promised time |
| `duration_min` | num | Minutes from order placed to delivered (secondary outcome) |
| `promised_min` | num | Minutes from order placed to promised time |
| **`workload`** | int | **Main explanatory variable.** Orders the courier had in hand when accepting this one, including this order: orders of the same courier with `grab_time ≤` this order's `grab_time` and `arrive_time >` it. Counted over all valid orders, including pre-booked ones. A delivery completed in the same second is not counted |
| `workload_grp` | factor | `workload` grouped as 1, 2, 3, 4+ (reference = 1) |
| `wave_id` | int | Courier's delivery wave containing this order |
| `wave_size` | int | Orders in that wave (alternative workload measure, as in Lu et al.) |
| `wave_start`, `wave_end` | int | Earliest acceptance and latest delivery among the wave's orders (rebuilt, because the raw `wave_start_time` has known errors) |
| `bundle_id` | int | Courier's bundle containing this order (numbered per courier) |
| **`bundle_size`** | int | Orders in the bundle. A **bundle** is a maximal run of a courier's orders whose in-hand periods (acceptance → delivery) overlap, directly or through a chain. Between two bundles the courier holds no order. Counted over all valid orders, including pre-booked ones |
| **`bundled`** | 0/1 | **Treatment for the causal analysis.** 1 if `bundle_size ≥ 2` (the order shared the courier with another order at some point); 0 = **solo** order, the comparison group |
| `bundle_start`, `bundle_end` | int | First acceptance and last delivery in the bundle |
| `bundle_prebook` | 0/1 | 1 if the bundle contains a pre-booked order (left out of the courier-time measure) |
| `max_held` | int | Built in `R/12_bundle_size_held.R`, not stored in `orders_clean.rds`. **Most orders the courier held at the same time** while this order was in hand. A chain A-B-C where A is delivered before C is accepted has `bundle_size` 3 but `max_held` 2. Used to split the by-size results by orders carried at once |
| `courier_share` | min | Built in `R/12_bundle_size_held.R`. This order's share of courier time: during each stretch, the minutes are split equally between the orders in hand. Shares add up exactly to the bundle's span (first acceptance → last delivery); a solo order's share is its own carry time |
| `carry_min` | num | Courier minutes on this order: acceptance → delivery |
| `distance_km` | num | Straight-line (haversine) distance, restaurant → customer |
| `pickup_km` | num | Straight-line distance, courier's location at acceptance → restaurant |
| `prep_min` | num | Minutes from order placed to the platform's estimated meal-ready time; NA if missing in raw data |
| `prep_missing` | 0/1 | 1 if `prep_min` is missing (7,444 sample orders) |

## Check of the workload measure

`dispatch_rider_meituan.csv` records, at 24 dispatch moments (all around 11:00), the orders each courier was carrying according to Meituan's system.
Computing our measure for the same courier at the same moment (62,044 courier snapshots):

- counts match exactly in 96.7% of snapshots, and are within one order in 99.6%;
- correlation 0.993; mean 2.03 orders (Meituan) vs 2.01 (ours);
- 98.7% of orders Meituan lists as in hand are also in hand by our rule.

Results: `output/tables/workload_check.csv`.
