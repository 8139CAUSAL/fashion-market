# Marketing: what each brand spends on the market's channels, day by day
# and area by area, and the pressure that spend puts on the households.
#
# The channels are the market's (Brand & Display, Paid Social, Paid
# Search, ...; a market may have none). Each brand spends a base on each
# channel every day, and its flights change that on the days they run:
#
#   add     so many dollars a day more, in the flight's areas
#   mult    the day's spend in its areas, multiplied (2 doubles it, 0 goes
#           dark)
#
# A flight runs on its weekdays from its first day to its last (none
# listed: every day), in its areas (none listed: everywhere, outside every
# area too). It is solid, or builds up over its ramp days, counting only
# the days it runs.
#
# Where the spend lands follows where people live. Each area's share of
# the homes is the summed density of its home tiles: the weights
# draw_homes() (city.R) places the households with. The base is spread
# over the areas by those shares, and an add flight's dollars over its own
# areas the same way; then the mult flights multiply. A day's charged
# spend on a channel is its spend in every area, to the cent, and a
# brand's marketing spend is the sum of its channels'.
#
# The spend reaches the households as pressure. An area's spend is taken
# as if it were spread over the whole city (its intensity), carried over
# from one day to the next by the channel's decay (as if the base had run
# before the season), and turned by the channel's response curve into a
# pressure from 0 towards 1: half the full effect at its half_sat dollars
# a day, steeper around it the higher its slope. Each morning a household
# feels every brand's pressure on each channel, times its segment's
# response to the channel, in two ways: a lift in its chance of shopping,
# and a pull toward the brand, split between the brand's stores and its
# online store by the channel's online lean.
#
# The default pressure model follows from the world file alone: no random numbers, and
# nothing fed back from sales. The three functions that work it out take
# what they need and keep nothing. Arrays keep every axis, even one of
# length 1 or 0 (a market with no channels).
#
# At Setup, marketing_install() keeps what the season reads (below), with
# the area shares read from the city world's patches. Each morning
# start_day() (market.R) puts the day's tables into mk$marketing; the
# households read them at their area bin and segment (mk$hh), and the
# tally charges each channel's spend (tally.R).

CHANNELS <- list()                 # the market's channels, as the world file holds them
CHANNEL_IDS <- character(); N_CHANNELS <- 0L
MARKETING_RESPONSE <- NULL         # segment x channel: each segment's response to each channel
MARKETING_PLANS <- list()          # each brand's plan (its base on each channel, its flights), as the file holds it
AREA_HOME_SHARES <- NULL           # each area bin's share of the homes, named by area id ("": outside every area)
MARKETING <- NULL                  # the season's schedule: marketing_schedule()'s arrays

# The world's marketing, installed: called by world_install() once the
# segments, the brands and the map (macro_install(), which builds the
# city's NetLogoR world) are in.
marketing_install <- function(W) {
  CHANNELS <<- W$marketing_channels
  CHANNEL_IDS <<- vapply(CHANNELS, function(ch) ch$id, "")
  N_CHANNELS <<- length(CHANNELS)
  MARKETING_RESPONSE <<- matrix(vapply(W$segments, function(s) vapply(CHANNEL_IDS, function(k) as.numeric(s$marketing_response[[k]]), 0),
                                       numeric(N_CHANNELS)), N_SEGMENTS, N_CHANNELS, byrow = TRUE, dimnames = list(SEGMENTS$id, CHANNEL_IDS))
  MARKETING_PLANS <<- lapply(W$brands, `[[`, "marketing")
  AREA_HOME_SHARES <<- setNames(area_home_shares(city_layer("land"), city_layer("density"), city_layer("area"), AREA_BINS), c(AREAS$id, ""))
  MARKETING <<- marketing_schedule(CHANNELS, MARKETING_PLANS, AREA_HOME_SHARES, SEASON_DAYS)
  invisible(TRUE)
}

# The morning's tables for day `t` (marketing_tables()).
marketing_today <- function(t = day) {
  if (identical(WORLD$ad_mode, "discrete")) return(contact_effects(t))
  ap <- MARKETING$area_pressure
  marketing_tables(array(ap[, , , t], dim(ap)[1:3]), CHANNELS, MARKETING_RESPONSE)
}

# Optional household delivery. Each day/brand/channel uses its own stream,
# with a stable order over household IDs. An area with no spend receives
# no new contacts even while its previous advertising is remembered.
contact_seed <- function(t, b, k) {
  key <- paste(series_day(t), BRANDS$id[b], CHANNEL_IDS[k], sep = ":")
  z <- as.double(P$seed)
  for (v in utf8ToInt(key)) z <- (z * 65599 + v) %% 2147483647
  as.integer(z)
}

marketing_contacts <- function(t = day) {
  hh <- mk$hh
  contacts <- vector("list", N_BRANDS * N_CHANNELS)
  for (k in seq_len(N_CHANNELS)) {
    ch <- CHANNELS[[k]]
    response <- MARKETING_RESPONSE[hh$segment, k]
    for (b in seq_len(N_BRANDS)) {
      intensity <- MARKETING$intensity[b, k, hh$bin, t] * response
      strength <- intensity ^ ch$slope
      probability <- strength / (strength + ch$half_sat ^ ch$slope)
      j <- (k - 1L) * N_BRANDS + b
      contacts[[j]] <- with_seed(contact_seed(t, b, k), which(runif(hh$n) < probability))
    }
  }
  contacts
}

# A fresh series starts with empty memory. Affinity is already reflected in
# delivery. The decision inputs and the optional log share the very same hits.
contact_effects <- function(t) {
  hits <- marketing_contacts(t)
  today$ad_hits <<- hits
  n <- mk$hh$n
  memory <- vector("list", length(hits))
  lift <- numeric(n)
  store <- online <- matrix(0, n, N_BRANDS)
  for (k in seq_len(N_CHANNELS)) {
    ch <- CHANNELS[[k]]
    for (b in seq_len(N_BRANDS)) {
      j <- (k - 1L) * N_BRANDS + b
      x <- if (series_day(t) == 1L) numeric(n) else ch$decay * mk$marketing$memory[[j]]
      h <- hits[[j]]
      x[h] <- x[h] + (1 - ch$decay)
      memory[[j]] <- x
      lift <- lift + ch$shop * x
      pull <- ch$appeal * x
      store[, b] <- store[, b] + pull * min(1, 1 - ch$online_lean)
      online[, b] <- online[, b] + pull * min(1, 1 + ch$online_lean)
    }
  }
  list(memory = memory, lift = lift, store = store, online = online)
}

marketing_pull <- function(table, h, b) {
  if (!is.null(mk$marketing$memory)) return(mk$marketing[[table]][cbind(h, b)])
  mk$marketing[[table]][cbind(mk$hh$bin[h], mk$hh$segment[h], b)]
}

# Each area bin's share of the homes: the world's areas, then outside
# every area, `n_bins` in all (as AREA_BINS counts them). A bin's share is
# the summed density of its home tiles over that of every home tile.
# `land`, `density` and `area` are the map's tiles (area 0: outside every
# area), read from the city world's patches with city_layer() at Setup, or
# from a draft map with macro_grids().
area_home_shares <- function(land, density, area, n_bins) {
  home <- which(land == LAND[["homes"]])
  d <- as.numeric(density[home])
  if (!(sum(d) > 0)) stop("the map has no homes, so marketing spend has no areas to be spread over", call. = FALSE)
  a <- as.integer(area[home])
  if (any(a < 0L | a >= n_bins)) stop(sprintf("the map has an area numbered outside 0 to %d", n_bins - 1L), call. = FALSE)
  bin_sum(ifelse_int(a > 0L, a, n_bins), d, n_bins) / sum(d)
}

# The season's marketing, from the brands' plans (`plans`: each brand's
# `marketing` as the world file holds it, its base on each channel and its
# flights) on the market's `channels`, with the area shares `w`
# (area_home_shares(), named by area id, outside every area last and named
# ""), over a season of `days` days. Arrays run brand x channel x area bin
# x day, or brand x channel x day; the channel axis follows the world's
# channels, in its order.
#
#   area_spend     dollars spent in each area each day: the base times the
#                  area's share, plus the add flights' dollars, times the
#                  mult flights' factors
#   spend          what's charged: each day's spend in every area, to the
#                  cent
#   marketing      brand x day: the brand's marketing spend, the sum of its
#                  channels' charged spend (whole cents, so exact)
#   intensity      an area's spend as if spread over the whole city: its
#                  spend over its share
#   carry          the intensity carried over: decay times the day
#                  before's, plus (1 - decay) times the day's, from the
#                  base on day 0
#   area_pressure  carry^slope / (carry^slope + half_sat^slope): 0 with
#                  nothing spent, towards 1
#   pressure       brand x channel x day: the pressure on the average
#                  household, the areas' pressures weighted by their shares
#
# An area with no homes (a share of 0) has no households, so it has no
# intensity, carry-over or pressure: NA. A plan the world's check refuses
# stops here, saying what's wrong, rather than giving wrong numbers.
marketing_schedule <- function(channels, plans, w, days, initial_carry=NULL) {
  need <- function(ok, path, what) if (!isTRUE(ok)) stop(path, " ", what, call. = FALSE)
  one <- function(x) is.numeric(x) && length(x) == 1L && is.finite(x)
  ids <- vapply(channels, function(ch) ch$id, "")
  need(!anyDuplicated(ids), "marketing_channels", "has a channel id twice")
  area_ids <- names(w)
  need(!is.null(area_ids), "the area shares", "must be named by area id")
  nb <- length(plans); nc <- length(ids); na <- length(w); nd <- as.integer(days)
  chan <- function(key) vapply(channels, function(ch) as.numeric(ch[[key]]), 0)
  half_sat <- chan("half_sat"); slope <- chan("slope"); decay <- chan("decay")

  # The base, brand x channel, spread over the areas by their shares, on
  # every day.
  base <- matrix(0, nb, nc)
  for (b in seq_len(nb)) {
    p <- sprintf("brands[%d].marketing", b)
    db <- plans[[b]][["daily_base"]]
    need(is.list(db) && is.list(plans[[b]][["flights"]]), p, "must hold a base spend on each channel and a list of flights")
    need(all(names(db) %in% ids), join_path(p, "daily_base"), "names a channel the market doesn't have")
    for (k in seq_len(nc)) {
      v <- db[[ids[k]]]
      need(one(v) && v >= 0, join_path(p, "daily_base", ids[k]), "must be a number of dollars a day, 0 or more")
      base[b, k] <- v
    }
  }
  s <- array(rep(as.vector(outer(base, w)), nd), c(nb, nc, na, nd))

  # The flights: each one's channel, areas, the days it runs and its
  # factor on each (1, or building up over its ramp days).
  runs <- list()
  for (b in seq_len(nb)) {
    flights <- plans[[b]][["flights"]]
    for (k in seq_along(flights)) {
      f <- flights[[k]]; p <- sprintf("brands[%d].marketing.flights[%d]", b, k)
      ci <- match(f$channel, ids)
      need(length(ci) == 1L && !is.na(ci), p, "is on a channel the market doesn't have")
      ar <- as.character(unlist(f$areas))
      at <- if (length(ar)) match(ar, area_ids[-na]) else seq_len(na)
      need(!anyNA(at), p, "names an area the map doesn't have")
      need(!anyDuplicated(at), p, "lists an area twice")
      need(one(f$from) && one(f$to) && f$from == round(f$from) && f$to == round(f$to) && f$from >= 1 && f$to <= nd && f$from <= f$to,
           p, sprintf("must run from one day to the same or a later day, within the season's %d days", nd))
      wd <- as.character(unlist(f$weekdays))
      need(all(wd %in% DAYS), p, "lists a weekday that isn't one of Mon to Sun")
      need(is.character(f$mode) && length(f$mode) == 1L && f$mode %in% FLIGHT_MODES, p, "must add or multiply")
      need(is.character(f$shape) && length(f$shape) == 1L && f$shape %in% FLIGHT_SHAPES, p, "must be solid or a ramp")
      need(one(f$amount) && f$amount >= 0, p, "must have an amount of 0 or more")
      d <- entry_days(as.integer(f$from), as.integer(f$to), wd)
      if (f$shape == "ramp") {
        need(one(f$ramp_days) && f$ramp_days >= 1, p, "must build up over 1 day or more")
        fac <- pmin(1, seq_along(d) / f$ramp_days)
      } else fac <- rep(1, length(d))
      if (f$mode == "add") need(sum(w[at]) > 0, p, "is in areas with no homes on the map: its spend would reach no one")
      runs[[length(runs) + 1L]] <- list(b = b, c = ci, at = at, d = d, fac = fac, mode = f$mode, amount = as.numeric(f$amount))
    }
  }
  # Adds first, spread over the flight's areas by their shares; then the
  # multiplies.
  for (r in runs) if (r$mode == "add") {
    s[r$b, r$c, r$at, r$d] <- s[r$b, r$c, r$at, r$d] + outer(w[r$at] / sum(w[r$at]), r$amount * r$fac)
  }
  for (r in runs) if (r$mode == "mult") {
    s[r$b, r$c, r$at, r$d] <- s[r$b, r$c, r$at, r$d] * rep(1 + r$fac * (r$amount - 1), each = length(r$at))
  }

  spend <- round(colSums(aperm(s, c(3L, 1L, 2L, 4L))), 2)              # brand x channel x day
  marketing <- round(colSums(aperm(spend, c(2L, 1L, 3L))), 2)          # brand x day

  # Pressure, area by area. The arrays are walked as vectors, a day at a
  # time (day is the last axis): K values a day.
  K <- nb * nc * na
  wv <- rep(rep(w, each = nb * nc), times = nd)
  intensity <- s / wv
  intensity[wv == 0] <- NA
  carry <- intensity
  dec <- rep(rep(decay, each = nb), times = na)
  prev <- initial_carry %||% rep(as.vector(base), times = na)                              # day 0: the base, as if it had run before
  for (t in seq_len(nd)) {
    i <- (t - 1L) * K + seq_len(K)
    prev <- dec * prev + (1 - dec) * intensity[i]
    carry[i] <- prev
  }
  sv <- rep(rep(slope, each = nb), times = na * nd)
  hv <- rep(rep(half_sat, each = nb), times = na * nd)
  area_pressure <- carry^sv / (carry^sv + hv^sv)

  # On the average household: over the areas with homes, by their shares.
  lived <- which(w > 0)
  ap <- aperm(area_pressure, c(3L, 1L, 2L, 4L))[lived, , , , drop = FALSE]
  pressure <- colSums(ap * rep(w[lived], times = nb * nc * nd))       # brand x channel x day

  list(area_spend = s, spend = spend, marketing = marketing, intensity = intensity, carry = carry,
       area_pressure = area_pressure, pressure = pressure)
}

# The morning's tables, from the day's pressure `S_today` (brand x channel
# x area bin: area_pressure on the day) on the market's `channels`, and
# the segments' responses `response` (segment x channel, the channels in
# the world's order). A household reads them at its area bin and segment
# (mk$hh):
#
#   lift    area bin x segment: the lift in its chance of shopping, the
#           sum over every brand and channel of the channel's lift at full
#           pressure, times the pressure, times the segment's response
#   store   area bin x segment x brand: the pull toward the brand's stores,
#           the sum over the channels of the channel's pull at full
#           pressure, times min(1, 1 - online lean), the pressure and the
#           response
#   online  the same, toward the brand's online store: times
#           min(1, 1 + online lean)
#
# An area bin with no homes has no pressure (NA), and so no row; no
# household lives there to read one.
marketing_tables <- function(S_today, channels, response) {
  dm <- dim(S_today)
  if (length(dm) != 3L) stop("the day's pressure must be brand x channel x area bin", call. = FALSE)
  nb <- dm[1L]; nc <- dm[2L]; na <- dm[3L]; ng <- dim(response)[1L]
  if (length(channels) != nc || dim(response)[2L] != nc) {
    stop(sprintf("the day's pressure, the channels and the responses disagree on how many channels there are (%d, %d, %d)",
                 nc, length(channels), dim(response)[2L]), call. = FALSE)
  }
  chan <- function(key) vapply(channels, function(ch) as.numeric(ch[[key]]), 0)
  appeal <- chan("appeal"); lean <- chan("online_lean")
  # Brand and area bin as rows (brand first), channels as columns.
  X <- aperm(S_today, c(1L, 3L, 2L))
  dim(X) <- c(nb * na, nc)
  # Each channel's pressure times k (one number per channel) and the
  # segments' responses, summed over the channels: brand x area bin x segment.
  by <- function(k) {
    out <- X %*% (t(response) * k)
    dim(out) <- c(nb, na, ng)
    out
  }
  list(lift = colSums(by(chan("shop"))),
       store = aperm(by(appeal * pmin(1, 1 - lean)), c(2L, 3L, 1L)),
       online = aperm(by(appeal * pmin(1, 1 + lean)), c(2L, 3L, 1L)))
}

# ---- For the page: the Marketing section's preview ------------------------------------

# The marketing a draft world would run, worked out as Setup would work it
# out (marketing_schedule()), with each area's share of the homes read
# from the draft's map (macro_grids()). Its `problems` are the world
# check's problems with the marketing (the channels, each segment's
# responses, each brand's plan) and with what the schedule rests on: the
# file itself, its version, the season's days and the map. While there
# are any, nothing is worked out. Otherwise, for each brand, in the
# world's order, with channels in the world's order and days 1 to the
# season's last:
#
#   spend      channel x day: what's charged on each channel each day
#   total      day: the brand's marketing spend, the sum of its channels
#   season     each channel's season total, and `all`, the brand's
#   pressure   channel x day: the pressure on the average household
#
# Nothing here draws a random number or keeps anything: the season
# installed is untouched.
MARKETING_PREVIEW_PATHS <- "^(version|season_days|macro|marketing_channels|segments\\[\\d+\\]\\.marketing_response|brands\\[\\d+\\]\\.marketing)(\\.|\\[|$)"

marketing_preview_file <- function(path) {
  W <- tryCatch(world_parse(read_text(path)), error = function(e) e)
  if (inherits(W, "error")) return(list(problems = list(list(path = "", message = conditionMessage(W), tiles = NULL))))
  problems <- Filter(function(p) !nzchar(p$path) || grepl(MARKETING_PREVIEW_PATHS, p$path), world_check(W))
  if (length(problems)) return(list(problems = problems))
  g <- macro_grids(W$macro)
  area_ids <- vapply(W$macro$areas, function(a) a$id, "")
  w <- setNames(area_home_shares(g$land, g$density, g$area, length(area_ids) + 1L), c(area_ids, ""))
  days <- as.integer(W$season_days)
  S <- marketing_schedule(W$marketing_channels, lapply(W$brands, `[[`, "marketing"), w, days)
  ids <- vapply(W$marketing_channels, function(ch) ch$id, "")
  by_channel <- function(x, b) lapply(seq_along(ids), function(k) I(as.numeric(x[b, k, ])))
  list(problems = list(), days = days,
       channels = lapply(W$marketing_channels, function(ch) list(id = ch$id, name = ch$name, colour = ch$colour)),
       brands = lapply(seq_along(W$brands), function(b) list(
         id = W$brands[[b]]$id,
         spend = by_channel(S$spend, b),
         total = I(as.numeric(S$marketing[b, ])),
         season = list(channels = I(round(as.numeric(rowSums(matrix(S$spend[b, , ], length(ids), days))), 2)),
                       all = round(sum(S$marketing[b, ]), 2)),
         pressure = by_channel(S$pressure, b))))
}
