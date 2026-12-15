# Fashion market: setup(), go(), and the settings that act live.
#
# One simulation, two paces:
#   season  one tick is a market day: every store's day, step by step
#   watch   one tick is a few seconds of store time (P$watch_speed / 30):
#           the steps it crosses; the page draws the market's traffic and a
#           store's floor as they are at that second
# The same seed gives the same season at either pace (tools/test-fashion.R
# checks it), because drawing and reporting never use the random numbers.
#
# The world. setup() starts a season in the installed world (world.R): its
# map, stores, layouts, brands, segments, and every setting as it stands.
# A new world is installed at Setup; until then, changes to the world wait.
# Live settings (a brand's levers, stock rules and price rules, a store's
# staffing, the market's weights) act from the moment they change; the page names brands and stores by id, so a change
# to one that isn't installed yet simply waits for Setup.
#
# NetLogoR. The map is a NetLogoR world whose patches carry each tile's
# land, density and area, and the households are NetLogoR turtles on it,
# holding their segment and size (city.R). The routes, the households'
# homes and areas, each store's area and the map the page draws are read
# from them with of(). mk$hh holds the households as plain vectors read
# from the turtles and the patches they stand on: a cache for speed, not
# a second source of truth. Word of mouth lives on the patches of a second
# NetLogoR world, one buzz variable per brand: each evening the day's
# shopping moves it and diffuse() spreads it to the neighbouring patches,
# and each morning the households in the market read the buzz on their
# own patch (market.R). Each store floor is also built as a NetLogoR world
# (floors.R), which nothing reads: shoppers and staff move on vectors.
#
# State. Everything else that changes while the season runs (budgets,
# tiers and memories, the shoppers on the floors, stock, the tallies)
# lives in plain vectors in global lists (mk, d, stock, ...), updated in
# place with `x$field[i] <<- value`: webR runs NetLogoR's agent tables,
# and environments, far slower than it updates a vector in place.

fl <- NULL; city <- NULL; hh_cache <- NULL; km_cache <- NULL
mk <- NULL; d <- NULL; legs <- NULL; staff <- NULL; vlog <- NULL; queues <- NULL; exits <- NULL
stock <- NULL; tally <- NULL; today <- NULL; ofr <- NULL; cal <- NULL; prev <- NULL; season_log <- NULL; ledger <- NULL
cat_price <- NULL; markdown <- NULL; marked_on <- NULL; pop <- NULL; launched <- NULL; today_promos <- NULL
day <- 0L; clock <- 0; next_step <- 0; season_over <- FALSE
P <- DEFAULTS
P_STOCK <- NULL; P_PRICE <- NULL
S <- NULL
selected <- list(household = NA_integer_, visit = NA_integer_, visit_day = NA_integer_, inspect = NULL)
homes_version <- 0L
world_version <- 0L

setup <- function(seed = P$seed, record_sales = FALSE, parent = NULL) {
  check_series(parent, WORLD)
  if (!is.null(parent) && seed != parent$seed) stop("A continuation must use the checkpoint seed")
  series_offset <<- series_origin(parent)
  launch_until <<- launch_end(WORLD$season_curve,parent$launch_until)
  P$seed <<- seed
  set.seed(seed)
  if (is.null(fl)) { fl <<- build_floors(); world_version <<- world_version + 1L }
  MAX_SERVERS <<- fl$max_servers
  if (is.null(city)) { city <<- build_city(); hh_cache <<- NULL }
  if (!is.null(parent)) {
    hh_cache <<- economic_profile(parent$households)
    hh_cache$agents <<- household_agents(hh_cache, hh_cache$n, MACRO$patch_m)
    world_version <<- world_version + 1L
  } else if (is.null(hh_cache) || is.null(hh_cache$agents)) {
    hh_cache <<- build_households()
    world_version <<- world_version + 1L
  }
  # Every household's cheapest way to every store, at today's weights.
  km_cache <<- trip_tables(city, hh_cache)
  n <- hh_cache$n
  # Each household's nearest store of each brand by its way there (0: the
  # brand has none it can reach), and how far, km.
  near_store <- matrix(0L, n, N_BRANDS); near <- matrix(Inf, n, N_BRANDS)
  for (b in seq_len(N_BRANDS)) {
    s <- which(STORES$brand == b)
    if (!length(s)) next
    best <- row_max(-km_cache$km[, s, drop = FALSE])
    near_store[, b] <- s[best$k]; near[, b] <- -best$max
  }
  # Word of mouth starts afresh: its world, and the patch each household
  # lives on (pxcor and pycor, and NetLogoR's number for it).
  wom <- wom_world()
  wom_at <- if (n) wom_patch(wom, hh_cache$x, hh_cache$y)
  mk <<- list(hh = hh_cache, km = km_cache$km, tcost = km_cache$cost, mode = km_cache$mode, fac = km_cache$fac,
              park_fail = matrix(0, n, max(1L, N_FAC)), near_km = near, near_store = near_store,
              grudge = matrix(0, n, N_BRANDS), last_brand = integer(n), budget_left = opening_wallet(hh_cache), customer = matrix(FALSE, n, N_BRANDS),
              wom = wom, wom_at = wom_at, wom_cell = if (n) cellFromPxcorPycor(wom, wom_at[, "pxcor"], wom_at[, "pycor"]) else integer(),
              tier = hh_cache$tier0, tier0 = hh_cache$tier0, spend = matrix(0, n, N_BRANDS), qualifying = vector("list", LOYALTY_DAYS), spend_day = 0L)
  # A subsequent fresh Setup must use its own starting tiers and preferences.
  if (!is.null(parent)) hh_cache <<- NULL
  prev <<- NULL
  season_log <<- list(n = 0L, m = matrix(0L, 3500L * SEASON_DAYS, 5), sales = numeric(3500L * SEASON_DAYS))
  day <<- 0L; season_over <<- FALSE
  selected <<- list(household = NA_integer_, visit = NA_integer_, visit_day = NA_integer_, inspect = NULL)
  # Rebuild the local plan even when Setup is repeated in the same process.
  PROD_DAY <<- PLANNED_DAY
  PROD_WEEK <<- week_of(PROD_DAY)
  opening_products <<- matrix(FALSE, N_BRANDS, N_PROD)
  init_catalogue()
  init_tally()
  init_ledger()
  new_today()
  init_calendar()
  resume_offers(parent)
  if (is.null(parent)) {
    init_stock()
  } else {
    restore_boundary(parent)
  }
  MARKETING <<- marketing_schedule(CHANNELS,MARKETING_PLANS,AREA_HOME_SHARES,SEASON_DAYS,parent$carry)
  start_day()
  homes_version <<- homes_version + 1L
  invisible(TRUE)
}

# One tick. Returns TRUE when the season is over.
go <- function() {
  if (season_over) return(TRUE)
  if (P$pace == "season") {
    advance(Inf)
    finish_day()
  } else {
    advance(clock + P$watch_speed / 30)
    if (day_over() && clock >= DAY_S + 900) finish_day()
  }
  season_over
}

finish_day <- function() {
  end_day()
  prev <<- list(d = d, legs = legs, staff = staff, today = today, vlog = vlog, day = day)
  homes_version <<- homes_version + 1L
  if (day >= SEASON_DAYS) { season_over <<- TRUE; return(invisible()) }
  start_day()
}

# The world the app opens with, from `root` (worlds/ and layouts/).
load_default_world <- function(root) {
  text <- paste(readLines(file.path(root, "worlds", "default.world.json"), warn = FALSE), collapse = "\n")
  problems <- world_load(text, file.path(root, "layouts"))
  if (length(problems)) stop("the default world has problems: ", paste(vapply(problems, function(p) paste0(p$path, ": ", p$message), ""), collapse = "; "))
  invisible(TRUE)
}

# ---- Live settings ------------------------------------------------------------------

# A brand or store named by id (or number): its number in the installed
# world, or NA if it isn't installed (the change waits for Setup).
brand_index <- function(b) if (is.character(b)) match(b, BRANDS$id) else as.integer(b)
store_index <- function(s) if (is.character(s)) match(s, STORES$id) else as.integer(s)

# A brand lever: price change or staffing (which sets every store of the
# brand, from this moment of the store day on).
set_lever <- function(name, brand, value) {
  L <- LEVERS[[name]]
  if (is.null(L)) stop("no lever called ", name)
  value <- clamp(as.numeric(value), L$min, L$max)
  if (L$kind == "int") value <- round(value)
  b <- brand_index(brand)
  if (is.na(b)) return(invisible(value))
  LEVERS[[name]]$value[b] <<- value
  if (name == "price") cat_price[b, ] <<- value * LIST_PRICE[b, ]
  if (name %in% c("cashiers", "assistants", "skill", "scan_s")) {
    for (s in which(STORES$brand == b)) set_store(s, name, value)
  }
  invisible(value)
}

# One store's staffing and service settings. Cashiers and fitting rooms go
# up to what its layout has.
set_store <- function(store, name, value) {
  f <- FIELDS$staff[[name]]
  if (is.null(f)) stop("no store setting called ", name)
  value <- as.numeric(value)
  if (f$kind == "int") value <- round(value)
  s <- store_index(store)
  if (is.na(s)) return(invisible(clamp(value, f$min, f$max)))
  lay <- STORES$format[s]
  hi <- switch(name, cashiers = fl$n_tills[lay], fitting_rooms = fl$n_cubicles[lay], f$max)
  value <- clamp(value, f$min, hi)
  S[s, name] <<- value
  row <- switch(name, fitting_rooms = FR_ROW + s, cashiers = TILL_ROW + s, assistants = STAFF_ROW + s, NA)
  if (!is.na(row) && !is.null(queues)) resize_queue(row, value, clock)
  invisible(value)
}

MARKET_FIELDS <- c("seed", names(FIELDS$market), "pace", "watch_speed")
set_market <- function(name, value) {
  if (!name %in% MARKET_FIELDS) stop("no setting called ", name)
  if (name == "pace") {
    if (!value %in% c("season", "watch")) stop("pace is season or watch")
  } else {
    value <- as.numeric(value)
    f <- FIELDS$market[[name]]
    if (!is.null(f)) value <- clamp(if (f$kind == "int") round(value) else value, f$min, f$max)
    if (name == "seed") value <- clamp(round(value), 1, .Machine$integer.max)
    if (name == "watch_speed") value <- clamp(value, 1, 36000)
  }
  P[[name]] <<- value
  invisible(value)
}

set_stock <- function(name, brand, value) {
  if (name == "allocation") {
    if (!value %in% ALLOCATIONS) stop("allocation is flat or learned")
  } else {
    f <- FIELDS$stock[[name]]
    if (is.null(f)) stop("no stock rule called ", name)
    value <- clamp(as.numeric(value), f$min, f$max)
    if (f$kind == "int") value <- round(value)
  }
  b <- brand_index(brand)
  if (!is.na(b)) P_STOCK[b, name] <<- value
  invisible(value)
}

# A brand's price rules: whether its promotions come off marked-down
# products (from this moment: today's prices are worked out again), and its
# sell-through target (what its markdowns behind plan measure against, from
# the next one).
set_pricing <- function(name, brand, value) {
  if (name == "promos_on_markdowns") {
    value <- isTRUE(as.logical(value))
  } else {
    f <- FIELDS$pricing[[name]]
    if (is.null(f)) stop("no price rule called ", name)
    value <- clamp(as.numeric(value), f$min, f$max)
    if (f$kind == "int") value <- round(value)
  }
  b <- brand_index(brand)
  if (is.na(b)) return(invisible(value))
  P_PRICE[b, name] <<- value
  if (name == "promos_on_markdowns" && !is.null(cal)) {
    prices_today()
    promos <- promo_rows(d$brand, d$reached[seq_len(d$v), , drop = FALSE])
    d$promo_row <<- promos$row; d$promo_off <<- promos$off; d$n_promo <<- dim(promos$off)[1L]
  }
  invisible(value)
}

# ---- Picks for the page ------------------------------------------------------------

pick_household <- function(h = NA) {
  if (is.na(h)) h <- ui_pick(seq_len(mk$hh$n))
  selected$household <<- as.integer(h)
  invisible(h)
}

# Follow a shopper: one in the store now (clicked, or at random), else any
# of today's visits there. Following opens the inspector on them too.
follow_visit <- function(store, v = NA) {
  if (is.na(v)) {
    here <- which(d$store == store & d$arrive <= clock & d$gone > clock)
    if (!length(here)) here <- which(d$store == store & d$arrive <= max(clock, DAY_S))
    v <- ui_pick(here)
  }
  if (length(v) && !is.na(v)) {
    selected[c("visit", "visit_day")] <<- list(as.integer(v), day)
    selected$inspect <<- list(kind = "shopper", store = as.integer(store), visit = as.integer(v), day = day)
  }
  invisible(v)
}

# A click on a store's floor: the nearest shopper or worker within 1.5 m.
# A shopper is followed and inspected; a worker is inspected.
inspect_at <- function(store, x, y) {
  f <- floor_agents(store, clock)
  ds <- (f$x - x)^2 + (f$y - y)^2
  dw <- (f$staff_x - x)^2 + (f$staff_y - y)^2
  best_s <- if (length(ds)) which.min(ds) else 0L
  best_w <- if (length(dw)) which.min(dw) else 0L
  s_d <- if (best_s) ds[best_s] else Inf; w_d <- if (best_w) dw[best_w] else Inf
  if (min(s_d, w_d) > 9) return(invisible(NA))
  if (w_d < s_d) {
    selected$inspect <<- list(kind = if (f$staff_role[best_w] == 1L) "cashier" else "assistant", store = as.integer(store),
                              server = as.integer(f$staff_id[best_w]), day = day)
    return(invisible(TRUE))
  }
  follow_visit(store, f$visit[best_s])
}

close_inspector <- function() { selected$inspect <<- NULL; invisible(TRUE) }
