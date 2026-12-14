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
| `calendar.csv` | One day × active item. Includes non-neutral demand events, season launch through day 14, product drops, scheduled markdown and replenishment actions, and every active day of promotions and offers. |
| `stores.csv` | One day × physical store or enabled online outlet, including idle days. `district` identifies the selling outlet's area. `:outside` and `:online` are reserved values. Online outlet IDs use `online:<brand_id>`. |
| `transactions.csv` | One completed shopping visit or one actually refunded unit. Household IDs are local to the run. `home_district` and `district` distinguish where the household lives from where it shopped. |
| `exposures.csv` | One realized marketing contact, labeled with its journey and eventual conversion. |
| `manifest.json` | Source fingerprint, Git commit and clean status when available, R and NetLogoR versions, world identity, run settings, ordered brands, coverage, upgrade notes, timings and SHA-256 digests. |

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
  Match `sale_day, sale_visit_id` to `day, visit_id` on the purchase.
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
  legacy export. No brand charge is allocated across stores or customers.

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
A separate random stream keyed by seed, day, brand and channel draws at
most one hit per household in household ID order. Zero spend or affinity
gives zero new hits. Memory starts at zero and updates as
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

## Batch and stitch

Save a JSON plan as `batch.json`. Each run accepts `world`, `out` and
optional `seed`, `ad_mode`, `stores`, `customers` and `exposures`.

```json
{
  "runs": [
    {"world":"worlds/default.world.json","seed":101,"out":"runs/one","stores":true},
    {"world":"worlds/default.world.json","seed":102,"out":"runs/two","stores":true}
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

**Each season starts afresh.** Budgets, starting loyalty, stock, word of
mouth, demand boosts, calendar, offers and marketing memory restart.
Stitch leaves customer, store and exposure files in their source runs.
Keep IDs and journeys scoped to those runs.

## Verification and runtime parity

```sh
Rscript tools/test-fashion.R
Rscript tools/test-fashion.R 91 5
Rscript tools/test-fm.R --full
node tools/test-browser.mjs --exports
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
the customer, outlet and brand data in the same webR session.

To repeat the browser comparison, export the default world as
`browser-default.json` in a fresh app session. Press Setup and run at day
speed to the end. Save Export CSV as `browser.csv`.

```sh
bin/fm run browser-default.json --out runs/repeat-a
bin/fm run browser-default.json --out runs/repeat-b
cmp runs/repeat-a/export.csv runs/repeat-b/export.csv
head -36 runs/repeat-a/export.csv > first.csv
bin/fm compare first.csv tools/.cache/baseline/day7.csv
bin/fm compare browser.csv runs/repeat-a/export.csv > parity.csv
```

The seven-day reference is a local pre-change capture from the original
91-day season stopped after day seven. A fresh checkout needs its own
reference for that command.

On this Mac, native R 4.5.3 with NetLogoR 1.0.6, jsonlite 2.0.0,
data.table 1.18.6.1 and digest 0.6.39 passed both original suites
(119 and 120 checks). The offline NetLogoR library from the bundled
image reports a build under R 4.6.0. The default 24,000-household,
seed-1 run reconciled 290,355 events to 2,093 outlet days and 455 brand
days. Both native replays matched the original full export byte for byte
and the first seven days matched by value. The native CSV SHA-256 was
`109059e9d6c56907ac4231eadb5bfc03fd4fb93becc9496dd785305def128628`.

Chromium running webR 0.6.0 at day speed matched all counts. Of 15,925
cells, 12 differed by exactly one cent, all for Ours. The unrounded
native outlet sums were within 0.0000001 of a half-cent boundary for
each. The table gives the browser amount minus the native amount.

| Day | Fields | Difference |
| --- | --- | --- |
| 9 | `store_gross_sales`, `store_net_sales` | +0.01 |
| 11 | `net_sales` | −0.01 |
| 12 | `online_gross_sales`, `net_sales`, `online_net_sales` | +0.01 |
| 16 | `gross_sales`, `online_gross_sales`, `net_sales`, `online_net_sales` | −0.01 |
| 19 | `gross_sales` | −0.01 |
| 52 | `cost_of_goods` | +0.01 |

`fm compare` returns 1 for these differences. **Keep all files for one
analysis on the same runtime.** For attribution and reconciled detail,
use the native run's own aggregate.
