# Fashion Market from the command line

Run `bin/fm` from this repository on macOS or Linux. The launcher uses
`Rscript --vanilla` and finds the model relative to itself. It works from
other directories too. Use `--repo ROOT` to select another compatible
model and layouts. All input and output paths, including paths in plans,
are relative to the working directory unless absolute.

Follow the [native R setup](../README.md#tests) for `jsonlite`, NetLogoR
1.0.6 and the three bundled shims. Create `tools/.cache/rlib` first if
needed. Install `digest` for run hashes and `data.table` for optional
detail files in a visible R library. The local library takes precedence.
The CLI runs offline and doesn't require a Git checkout.

## Run a season

```sh
bin/fm check worlds/default.world.json
bin/fm run worlds/default.world.json --out runs/base
bin/fm run worlds/default.world.json --out runs/detail --stores --customers
bin/fm run worlds/default.world.json --out runs/paths --seed 101 \
  --ad-mode discrete --stores --customers --exposures
```

`--stores`, `--customers` and `--exposures` independently select extra
files. **Choosing discrete advertising changes the simulation.** Turning
on any recording flag leaves the selected simulation unchanged.

Each run saves the validated, upgraded world with resolved layouts, the
effective seed and any ad mode override in `world.json`. Import that file
in Setup or use it as another run's input to replay the scenario. The
browser and CLI use the same model files. The CLI uses season pace.

## Continue a series

The **world JSON** is an editable plan. A **checkpoint** saves the retail
economy at closing time, after the last evening's updates and before the
next morning. Keep both. Each `run` starts fresh unless you provide
`--resume` with a previous run directory or a `.fmstate` file. Each
completed run writes `checkpoint.fmstate` automatically.

```sh
bin/fm run worlds/default.world.json --out runs/first --seed 101 --ad-mode discrete
bin/fm run runs/first/world.json --resume runs/first --out runs/next --stores --customers
```

For a different second period, edit a copy of `runs/first/world.json`
or use `fm build` and pass that new plan to the second command. Each
plan starts on local day 1, a Monday. The series continues at the previous
`elapsed_days + 1`. Use whole weeks at intermediate boundaries to keep
weekdays aligned. The parent supplies the seed and random stream. Keep
the same ad mode. The CLI inherits it when the world omits `ad_mode`.

- Keep the household count and population mix, map, parking, venues,
  ordered segment, category, brand, store, product, tier and channel IDs,
  store locations and online outlets compatible. The importer checks
  those identities before applying state.
- Change future plans such as prices, campaigns, promotions and
  replenishment. Products already on sale keep their launch history,
  stock and markdowns. Inventory in transit arrives on its original
  schedule. Size the **initial** buy for the intended series. A second
  plan draws on remaining stock and can sell out.
- Each brand sends an offer ID once per series. To send a new campaign,
  change **Offer ID** under **Setup → Offers**. An offer can end up to 182 days beyond its sending
  period. Its original recipients, holdout, terms and unused coupons
  survive until expiry even if the next plan omits it. Only the send
  period pays the cost. Local reports measure the current period.
- Paydays, ad contacts, loyalty, returns and deliveries follow elapsed
  time. Open returns keep the original window, price, cost and seller.
  The next morning applies the new plan to the restored state. Daily
  tallies and completed visits remain with the run that recorded them.

In the browser, finish the run and choose **Exports → Save checkpoint**.
Keep **Setup → Export world** as the matching plan. Open **Setup →
Continue a previous run**, select the checkpoint, edit or import the next
plan, then click **Continue from checkpoint** and **Go**. The header
**Setup** button always starts fresh. An imported file can be reused to
branch another scenario.

### Household economics and market demand

`bin/fm schema` describes the fields, units and defaults. Existing version
12 files acquire the following settings when loaded. The world builder,
browser and CLI all use the same R defaults.

| Control | World field | Meaning |
| --- | --- | --- |
| Macro world → Areas | `budget` | A 13-week apparel reference at 5%. The weekly income editor displays `budget / 0.65`. A weekly income of $1,000 corresponds to `budget = 650`. |
| Areas and outside-area defaults | `middle_income`, `high_income` | Weekly class thresholds, initially $600 and $1,500, applied after segment and household variation. |
| Shoppers | `segments[].budget` | Multiplier on area income. The same household keeps its individual earnings factor. |
| Shoppers | `weekly_pay_share` | Fraction on a seven-day cycle, initially 0.5. Others are paid every 14 days. Phases are staggered. |
| Shoppers | `discretionary_share`, `wallet_periods` | Apparel share of each pay period's income, initially 0.05. The cap is initially three of these allowances. |
| Season | `season_curve.launch_lift`, `launch_weeks` | Initially 0.18 for the first two series weeks. A continuation can shorten the window. An ended launch stays closed. |
| Season | `season_curve.drop_lift`, `clearance_lift` | Maximum lifts of 0.10 and 0.12, scaled to new arrivals and clearance stock. Set any lift to 0 to disable it. |

A fresh household starts partway through a pay cycle with some savings.
A continuation keeps the balance up to the new cap. Purchases and
delivery charges debit it, while paydays and refunds credit it up to the
cap. The shopping multiplier is `sqrt(max(0, balance / allowance))`.
The initial brand tiers reflect the configured shares, preference and
income. Starting status provides a floor for 90 days. Each evening from
series day 91, the last 91 days of net merchandise spend determine each
tier, including downgrades.

### Change household count or other inputs

In **Setup → Draw your world → Macro world → Map settings**, move
**Households** from 24,000 to 5,000. The existing slider covers 0 to
60,000 in steps of 500. Its numeric value goes into `macro.households`.
Preview and Export world use the draft. Setup installs the new population.

For the equivalent headless change, save the following as `small.R`.

```r
W$macro$households <- 5000L
```

```sh
bin/fm build worlds/default.world.json small.R -o runs/small.json
bin/fm diff worlds/default.world.json runs/small.json
bin/fm run runs/small.json --out runs/small --seed 101
```

A patch runs as R code with the world list `W` and model helpers available.
Use trusted scripts only. Build validates the result before writing it.
`diff` compares the supplied JSON at indexed setting paths. A world that
uses layout references can differ from a resolved file in those paths too.

| Command | Result |
| --- | --- |
| `schema` | Engine settings as JSON |
| `check WORLD` | Validation messages with engine paths and upgrade notes |
| `events WORLD` | Combined and individual daily demand multipliers |
| `calendar WORLD` | The same active-item table a run saves, without running the model |
| `compare A.csv B.csv` | Differing cells by key, including missing rows or columns. Money compares to cents, pressure to four decimals, counts exactly. Decimal padding is immaterial. |
| `--help` | Full command syntax |

Data goes to stdout and diagnostics to stderr. Exit codes are 0 for success,
1 for run failure or a CSV difference, 2 for a rejected world and 3 for
invalid usage. `diff` prints a change table and succeeds when settings differ.

## Download from the browser

Click **Exports** in the header, or open **Scorecard → CSV exports**.
Downloads use the installed season, including live changes made during
the run. The calendar describes the installed world's full schedule.
Daily results, stores and transactions include only completed days. The
browser keeps the original daily filename `fashion-market-season-day-N.csv`.
The CLI calls the same aggregate `export.csv`.

**Exposures** becomes available when the season finishes so that paths
without a purchase can be labeled correctly. With **Shared pressure**,
only offer sends have household IDs. For paid contacts, select **Setup →
Marketing → Household ads**, press **Setup** and run the season. This
sets `ad_mode` to `discrete` for every brand and can change sales.
Selecting a mode in the draft does not change the season in progress.

Download results before reloading or starting a new season. The browser
keeps the recording in memory and resets it on a successful Setup. If
validation fails, the previous recording stays available. Use `bin/fm`
for large batches or a saved run with a manifest.

## Read the exports

| File | Grain and meaning |
| --- | --- |
| `export.csv` | One day × brand in installed order, straight from `export_csv()`. The default has 455 rows and 35 columns, with two columns per configured paid channel. Brand and family are display names. |
| `calendar.csv` | One day × active item. Includes non-neutral demand events, the remaining enabled launch days, new product drops, scheduled markdown and replenishment actions, and every active day of promotions and offers. |
| `stores.csv` | One day × physical store or enabled online outlet, including idle days. `district` identifies the selling outlet's area. `:outside` and `:online` are reserved values. Online outlet IDs use `online:<brand_id>`. |
| `transactions.csv` | One completed shopping visit or one actually refunded unit. Household IDs persist within a series. `series_day` counts from its start and `economic_class` describes the household in this period. `home_district` and `district` distinguish where the household lives from where it shopped. |
| `exposures.csv` | One realized marketing contact, labeled with its journey and eventual conversion. |
| `checkpoint.fmstate` | Compressed end-of-run state for continuation and paired replays. |
| `manifest.json` | Parent and checkpoint hashes, `series_offset`, `elapsed_days`, source fingerprint, Git commit and clean status when available, R and NetLogoR versions, world identity, run settings, ordered brands, coverage, upgrade notes, timings and SHA-256 digests. |

**Range and calendar** lets you name a promotion and apply it to a range,
categories or products. A markdown entry records its action days. The new
price can persist beyond those days. **Offers** has separately configurable
names, audience, holdout, dates and send costs. The default launch and
loyalty offers have 10% and 15% holdouts. The exporter reads the configured
draw for each offer, including any renamed offers.

### Sales, traffic and refunds

- Use `event_id` within a run. A `purchase` counts one paid visit regardless
  of basket size. An unpaid `visit` also counts toward traffic. Store
  receipts and online orders count the paid visits in each channel.
- `full_price_value - discount = gross_spend` for merchandise. Delivery
  charges remain separate. `net_spend = gross_spend - return_amount`.
- A `refund` has positive `return_amount`, negative net, one returned unit
  and zero visits or sold units. Its day is the actual posting day. A due
  date, unsuccessful return trip or future return creates no refund row.
  Match `series_offset + sale_day` and `sale_visit_id` to the purchase's
  `series_day` and `visit_id`. Local `sale_day` can be zero (the previous
  period's last day) or negative. Use the appropriate branch's files.
  The refunded ledger line lies in that purchase's inclusive
  `first_line_id` through `last_line_id` range. The original seller,
  channel and tier stay on the refund. `return_store_id` identifies the
  receiving store or `:post`.
- Store cost of goods subtracts returned cost for restocked and written-off
  units. Write-offs appear separately. Staffing and logistics belong to
  physical stores. Fulfilment, shipping and delivery charges belong to the
  brand's online outlet.
- Marketing spend, scheduled pressure, offer send cost and postal return
  costs stay at brand level. The season-end stock writedown is outside the
  legacy export. The scorecard values each run as if it closed then.
  When combining contributions across a series, count the writedown only
  at the last close since the stock carries forward. Brand charges stay
  separate from store and customer totals.

**Reconcile before rounding.** Detail files preserve binary64 prices with
up to 17 significant digits. A discounted item can have a fractional cent.
For exact replication, sum visits in file order by day, outlet and home
bin, then sum bins in map order with outside last. Sum refund lines within
`return_batch` and selling outlet, then add batches in posting order.
Compute raw outlet net first. Combine outlets in installed order for each
brand and channel and round each published amount independently with R's
`round(x, 2)`. Summing pre-rounded children can move a total by one cent.
[The reconciliation test](../tools/fm-reconcile.R) shows the parser,
grouping and cent comparisons, including half-cent cases.

## Build attribution paths

`--exposures` writes the realized contacts even when `--customers` is
absent. Check `exposure_coverage` in the manifest before using the file.

| Mode | Coverage with `--exposures` | Effect on shopping |
| --- | --- | --- |
| `pressure`, the default | `offers_only`, with a warning | Existing shared area and segment pressure |
| `discrete` | `offers_and_paid` | Household contacts and their decaying memory |

An offer contributes one `email_offer` row for each recipient on the first
morning. `offer_id` and `offer_name` retain the configured identity. The
engine models sends. It has no separate email open or click event. Held-out
households get no touch for that offer. Possession, redemption, markdowns
and promotions do not add sends.

Discrete mode considers **every household before it decides to shop** for
every configured brand and paid channel. With the default channels these
are `brand_display`, `paid_social` and `paid_search`. Let `x` be today's
flight-adjusted intensity for the household's home area multiplied by its
segment's channel response. The probability of a hit is
`x^slope / (x^slope + half_sat^slope)`. This is a modeling assumption.
A separate random stream keyed by seed, series day, brand and channel draws at
most one hit per household in household ID order. Zero spend or affinity
gives zero new hits. Memory starts at zero for a fresh series and updates as
`decay * previous + (1 - decay) * hit`. It affects shopping lift, brand
appeal and online choice. Carry-over adds no rows. Scheduled `spend_*`
and `pressure_*` still describe the media plan.

To construct a path, group by run and `journey_id` and sort by `day` then
`sequence`. Offers precede paid contacts within each morning. Sequence
breaks simultaneous ties deterministically. There are no observed clock
times within a phase.

The first subsequent paid visit by the same household at the **issuing
brand** ends the path, including same-day purchases. Join
`conversion_day, conversion_visit_id` to `day, visit_id` in the customer
file. A sister-brand checkout doesn't close the path. Each contact on a
converted path has `conversion = 1`, so count distinct journeys. A path
still open at season end has `conversion = 0`, including contacts received
by households that never shopped. Refunds do not undo a conversion.
Households with no touch and paid visits without a prior touch create no
exposure rows. Use the transaction log to count all purchases.
Journey labels close at each run boundary. The checkpoint carries ad
memory forward. It leaves previous CSV labels untouched. For paths
spanning runs, join contacts and purchases by series, household and
brand in elapsed-day order, with touches before purchases each day.

## Batch and stitch

Save a JSON plan as `batch.json`. Each run accepts `world`, `out` and
optional `resume`, `seed`, `ad_mode`, `stores`, `customers` and `exposures`.

```json
{
  "runs": [
    {"world":"worlds/default.world.json","seed":101,"out":"runs/one","stores":true},
    {"world":"worlds/default.world.json","resume":"runs/one","out":"runs/two","stores":true}
  ]
}
```

Run `bin/fm batch batch.json --jobs 2`. Each simulation runs in a fresh
R process. Choose concurrency based on memory and disk. A seven-day test
with 24,000 households, three paid channels, discrete mode and all exports
recorded 1,156,929 contacts. Maximum resident memory was about 929 MiB
for one run, with a 74 MiB exposure file. Longer seasons need more disk
for daily spools and the final CSVs. Measure your own scenario before
increasing concurrency.

The CLI stages files beside the destination and publishes a completed
directory after verification. Repeating the command skips only matching
runs with valid hashes. Use `--force` on `run` or `batch` to rebuild a
managed run. Keep other files outside run directories. An interrupted
batch can be restarted with the same command. A hard kill may leave an
unpublished `.partial-` directory that is ignored on restart.

Save this as `series.json` and run `bin/fm stitch series.json --out runs/series`.

```json
{"start":"2025-01-06","runs":["runs/one","runs/two"]}
```

Choose a Monday and a new output directory. All seasons except the last
must contain whole weeks. Stitch verifies run files, source identity,
R and NetLogoR versions, ad mode, ordered brands, headers and weekday
alignment. It prefixes each aggregate and calendar record with `run`
(one-based position), ISO `date` and `t` (one-based day across runs).
It preserves the original fields and saves the plan, input manifests and
stitched file hashes.

Each `manifest.json` records `checkpoint_sha256` for its saved boundary
and `parent_state_sha256` for the exact checkpoint imported (null on a
fresh run). Batch resolves parents before children even if the plan lists
them out of order. It rejects cycles. Stitch verifies the parent hash,
elapsed days and seed at each link. A plan containing only independent
fresh runs produces a warning and `series_mode: independent`. Stitch
leaves the source checkpoints and all detail CSVs in their own directories.

### Paired replays

For an intervention beginning in period two, save the following batch
plan alongside your edited `alternative.json` and the other world files.
Only the initial run sets the seed. Base and alternative import the same
pre-change state. Their third periods use the same plan but each follows
its own second period.

```json
{
  "runs": [
    {"world":"first.json","out":"runs/start","seed":101},
    {"world":"second.json","out":"runs/base2","resume":"runs/start"},
    {"world":"alternative.json","out":"runs/alt2","resume":"runs/start"},
    {"world":"third.json","out":"runs/base3","resume":"runs/base2"},
    {"world":"third.json","out":"runs/alt3","resume":"runs/alt2"}
  ]
}
```

Run with `bin/fm batch paired.json --jobs 2`. Stitch `start, base2, base3`
and `start, alt2, alt3` separately, using each run's directory path. Paid
contacts use the same keyed random draws across branches. Shopping draws
start from the same saved stream and can diverge as behaviour changes.

## Verification and runtime parity

```sh
Rscript tools/test-fashion.R
Rscript tools/test-fashion.R 91 5
Rscript tools/test-fm.R --full
Rscript tools/test-series.R
node tools/test-browser.mjs --exports --native-checkpoints
```

The CLI test covers both modes and all eight recording combinations,
renamed offers, configurable promotions, zero households, dark channels,
unpaid visits, partial returns, cross-channel returns, non-converters and
batch recovery. It deliberately introduces a one-cent error and a duplicate
refund to check that reconciliation detects both.

The browser test uses Chromium and Playwright. Add
`--webr=/path/to/webr/dist` for a local webR 0.6.0 package. It reopens
a draft with two empty selections and an overlapping markdown, repairs
the entries through the editor, downloads all five CSVs and reconciles
the customer, outlet and brand data before and after a continuation.
The optional `--native-checkpoints` test also requires the native CLI.
The series tests compare a split run with an uninterrupted fortnight,
track pending obligations and verify branch ancestry.

To repeat the browser comparison, export the default world as
`browser-default.json` in a fresh app session. Press Setup and run at day
speed to the end. Save Export CSV as `browser.csv`.

```sh
bin/fm run browser-default.json --out runs/repeat-a
bin/fm run browser-default.json --out runs/repeat-b
cmp runs/repeat-a/export.csv runs/repeat-b/export.csv
bin/fm compare browser.csv runs/repeat-a/export.csv > parity.csv
```

The replenishing wallet and rolling loyalty rules change simulation
results. Capture a new reference when comparing versions. Use the same
runtime for both branches of a comparison because floating-point rounding
can vary between native R and webR. Reconcile each detail export against
its own run's aggregate.
