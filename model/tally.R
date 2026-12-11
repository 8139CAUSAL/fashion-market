# The season's tallies. Every number on every tab is a sum of what
# individual agents did: each visit's outcome, each receipt, each wait, each
# unit taken off a rack, each return, recorded by day, the area the
# household lives in and outlet (a store, or a brand's online store: outlet
# N_STORES + b), so any filter (a brand, an area, a store, a channel) is a
# sum over the same records. "Ours" is our family of brands.
#
# Sales are gross, as rung up; refunds are booked on the day of the return,
# against the outlet that made the sale (returns.R), so net sales are sales
# less refunds, by day, outlet, brand and channel.
#
# A day's row is written from its visits: finally at closing (end_day), and,
# while the day runs, as it stands at the store clock (tally_live, before
# the page's reports), so the season so far includes today so far.

init_tally <- function() {
  D <- SEASON_DAYS
  A <- AREA_BINS
  per_outlet <- function() array(0, c(D, A, N_OUTLETS))
  tally <<- list(
    visits = array(0L, c(D, A, N_OUTLETS, N_OUTCOMES)),             # shopping visits by how they ended (online: the first four)
    tried = array(0L, c(D, A, N_STORES)),                           # of them, went to a fitting room
    in_market = matrix(0, D, A), stayed_home = matrix(0, D, A),
    sales = per_outlet(), units = per_outlet(), cogs = per_outlet(), full = per_outlet(),   # as rung up (gross)
    refunds = matrix(0, D, N_OUTLETS), ret_units = matrix(0, D, N_OUTLETS),                # returns, against the outlet that sold
    ret_back_cost = matrix(0, D, N_OUTLETS), ret_lost_cost = matrix(0, D, N_OUTLETS), ret_lost_units = matrix(0, D, N_OUTLETS),   # at cost: back in stock, written off
    trips = matrix(0, D, N_STORES), taken_back = matrix(0, D, N_STORES),                   # return trips to each store, and the items its tills took back
    refund_s = matrix(0, D, N_STORES),                                                     # ... and the cashiers' time it took, s
    orders = matrix(0, D, N_BRANDS), fulfilment = matrix(0, D, N_BRANDS), shipping = matrix(0, D, N_BRANDS),
    delivery = matrix(0, D, N_BRANDS),                                                     # online: orders, their costs, and delivery charges paid
    post_parcels = matrix(0, D, N_BRANDS), post_cost = matrix(0, D, N_BRANDS),             # returns by post
    wallet_refunds = array(0, c(D, N_SEGMENTS, N_BRANDS)),
    staff_cost = matrix(0, D, N_STORES), offer_cost = matrix(0, D, N_BRANDS),
    marketing = matrix(0, D, N_BRANDS),                              # marketing spend: the sum of the brand's channels (marketing.R)
    spend = array(0, c(D, N_BRANDS, N_CHANNELS)),                    # ... on each channel
    pressure = array(0, c(D, N_BRANDS, N_CHANNELS)),                 # each channel's pressure on the average household (0 to 1)
    deliveries = matrix(0, D, N_STORES), shipped = matrix(0, D, N_STORES), logistics = matrix(0, D, N_STORES),   # charged as stock leaves the DC
    writedown = matrix(0, D, N_BRANDS),                              # stock left at the season's end, less what it fetches
    fr_wait = matrix(0, D, N_STORES), fr_waits = matrix(0, D, N_STORES),
    till_wait = matrix(0, D, N_STORES), till_waits = matrix(0, D, N_STORES),
    util = array(0, c(D, N_STORES, 4)),                              # fitting rooms, tills, assistants; tills' time on returns
    size_req = matrix(0, D, N_STORES), size_fill = matrix(0, D, N_STORES),
    wallet = array(0, c(D, N_SEGMENTS, N_BRANDS)),                   # spend by segment and brand
    dwell = array(0, c(D, 2, 46)),                                   # minutes in store, 2-minute bins: bought, didn't
    dwell_stats = matrix(c(0, 0, 0, Inf, -Inf), D, 5, byrow = TRUE,
                         dimnames = list(NULL, c("n", "sum", "sumsq", "min", "max"))),
    stock = array(0, c(D, N_STORES, N_CATS)),                        # units on hand at the end of the day
    customers = matrix(0, D, N_BRANDS + 1),                          # households by the brand they last bought from
    ever = matrix(0, D, N_BRANDS + 1),                               # households that have bought from each brand; from competitors only
    share = matrix(0, D, 3),                                         # in-market households: bought ours (our family), another, nothing
    late = numeric(D),
    follow_on = matrix(0, D, A),                                     # follow-on store visits (made from the door of another store), by area
    dest_visits = matrix(0, D, N_STORES), next_visits = matrix(0, D, N_STORES),   # store visits: destination of the outing, or a stop made from the door of another
    drawn = matrix(0, D, N_STORES),                                  # outings that chose the store as their destination
    outings = matrix(0, D, length(OUTING_ENDS)),                     # shopping and return outings home, by how they ended
    outing_mode = matrix(0, D, 2),                                   # ... by car, on foot
    stops = matrix(0, D, MAX_SEASON_STOPS),                          # shopping outings home by how many stores they visited (0, 1, 2, ...)
    shoppers = numeric(D), purchases = numeric(D),                   # households with a store visit; paid store visits
    parked = matrix(0, D, max(1L, N_FAC)), no_space = matrix(0, D, max(1L, N_FAC)),   # cars that parked, and that found it full, by facility
    peak = matrix(0, D, max(1L, N_FAC)),                             # most cars in each facility at once
    at = c(day = 0, clock = 0)                                       # when today's row was last written
  )
}

new_today <- function() {
  today <<- list(in_market = integer(AREA_BINS), stayed_home = integer(AREA_BINS), in_market_hh = integer(),
                 offer_cost = numeric(N_BRANDS), fr_q = matrix(0, N_STORES, DAY_S / 300), till_q = matrix(0, N_STORES, DAY_S / 300),
                 size_req = numeric(N_STORES), size_fill = numeric(N_STORES),
                 deliveries = numeric(N_STORES), shipped = numeric(N_STORES), logistics = numeric(N_STORES),
                 refunds = numeric(N_OUTLETS), ret_units = numeric(N_OUTLETS), ret_back_cost = numeric(N_OUTLETS),
                 ret_lost_cost = numeric(N_OUTLETS), ret_lost_units = numeric(N_OUTLETS), taken_back = numeric(N_STORES), returned = integer(),
                 orders = numeric(N_BRANDS), fulfilment = numeric(N_BRANDS), shipping = numeric(N_BRANDS), delivery = numeric(N_BRANDS),
                 post_parcels = numeric(N_BRANDS), post_cost = numeric(N_BRANDS))
}

# Today's row, brought up to the store clock while the day runs (the page
# calls this before its reports). Nothing before the day starts, and the
# row is final once the day has been tallied at closing.
tally_live <- function() {
  if (season_done() || clock <= 0 || (tally$at[["day"]] == day && tally$at[["clock"]] == clock)) return(invisible())
  tally_day(clock)
}

# Writes today's row of every tally from the day's visits as they stand at
# store time `t` (Inf: the whole day, at closing). Visits count once they've
# ended; costs, waits and busy time up to `t`.
tally_day <- function(t = Inf) {
  i <- day
  if (i > SEASON_DAYS) return(invisible())
  span <- min(t, DAY_S)                        # seconds of the store day so far
  trip <- d$ret                                # a trip to return items isn't a shopping visit
  ended <- d$outcome > 0L & !trip
  paid <- d$outcome == 1L
  A <- AREA_BINS
  key <- ((d$outcome[ended] - 1L) * N_OUTLETS + (d$outlet[ended] - 1L)) * A + d$bin[ended]
  tally$visits[i, , , ] <<- array(tabulate(key, A * N_OUTLETS * N_OUTCOMES), c(A, N_OUTLETS, N_OUTCOMES))
  k2 <- (d$outlet - 1L) * A + d$bin
  dim2 <- c(A, N_OUTLETS)
  floor <- !d$online
  tally$tried[i, , ] <<- array(tabulate(k2[d$tried & ended & floor], A * N_STORES), c(A, N_STORES))
  tally$sales[i, , ] <<- array(bin_sum(k2, d$sales, prod(dim2)), dim2)
  tally$units[i, , ] <<- array(bin_sum(k2, d$units, prod(dim2)), dim2)
  tally$cogs[i, , ] <<- array(bin_sum(k2, d$cogs, prod(dim2)), dim2)
  tally$full[i, , ] <<- array(bin_sum(k2, d$full_value, prod(dim2)), dim2)
  # Returns booked so far today, and the online stores' orders and costs.
  for (f in c("refunds", "ret_units", "ret_back_cost", "ret_lost_cost", "ret_lost_units", "taken_back", "orders", "fulfilment",
              "shipping", "delivery", "post_parcels", "post_cost")) tally[[f]][i, ] <<- today[[f]]
  tally$trips[i, ] <<- tabulate(d$store[trip & d$outcome > 0L], N_STORES)
  # In the market: those who stayed home, and the households (not visits:
  # a household may visit several stores) with a visit that has ended (all
  # of them, at closing), or an outing that ended without one (no
  # parking, too late).
  shoppers <- unique(c(d$hh[ended], if (!is.null(og) && og$n) og$hh[og$kind == OG_SHOP & !is.na(og$t_home) & og$t_home <= t & og$n_visits == 0L]))
  tally$in_market[i, ] <<- today$stayed_home + tabulate(mk$hh$bin[shoppers], A)
  tally$stayed_home[i, ] <<- today$stayed_home

  staff_n <- S$cashiers * WAGE[["cashier"]] + S$assistants * WAGE[["assistant"]]
  tally$staff_cost[i, ] <<- staff_n * span / 3600
  tally$spend[i, , ] <<- MARKETING$spend[, , i] * span / DAY_S         # each channel's charged spend, as the day goes
  tally$marketing[i, ] <<- MARKETING$marketing[, i] * span / DAY_S     # ... and their sum
  tally$pressure[i, , ] <<- MARKETING$pressure[, , i]
  tally$offer_cost[i, ] <<- today$offer_cost
  tally$deliveries[i, ] <<- today$deliveries
  tally$shipped[i, ] <<- today$shipped
  tally$logistics[i, ] <<- today$logistics
  # At the season's end (the last day's closing), the stock left is
  # written down to what it fetches: the brand's salvage value, of cost.
  if (is.infinite(t) && i == SEASON_DAYS) tally$writedown[i, ] <<- (1 - P_STOCK$salvage) * stock_left_cost()

  # Waits (those over by `t`) and how busy each store's fitting rooms, tills
  # (selling and taking returns back) and assistants were up to `t`.
  m <- legs$m[seq_len(legs$n), , drop = FALSE]
  st <- m[, "store"]; kind <- m[, "kind"]
  over <- m[, "t1"] <= t
  dur <- m[, "t1"] - m[, "t0"]
  busy <- pmax(0, pmin(m[, "t1"], t) - m[, "t0"])
  for (k in c(WAIT_FR, WAIT_TILL)) {
    on <- kind == k & over
    w <- bin_sum(st[on], dur[on], N_STORES); n <- tabulate(st[on], N_STORES)
    if (k == WAIT_FR) { tally$fr_wait[i, ] <<- w; tally$fr_waits[i, ] <<- n } else { tally$till_wait[i, ] <<- w; tally$till_waits[i, ] <<- n }
  }
  busy_fr <- bin_sum(st[kind == TRY], busy[kind == TRY], N_STORES)
  till <- kind == PAY | kind == REFUND
  busy_till <- bin_sum(st[till], busy[till], N_STORES)
  sm <- staff$m[seq_len(staff$n), , drop = FALSE]
  refunds <- sm[, "job"] == JOB_REFUND                                 # cashiers' refunds; the rest are assistants' jobs
  job_s <- pmax(0, pmin(sm[, "t1"], t) - sm[, "t0"])
  tally$refund_s[i, ] <<- bin_sum(sm[refunds, "store"], job_s[refunds], N_STORES)
  busy_staff <- bin_sum(sm[!refunds, "store"], job_s[!refunds], N_STORES)
  cap <- function(n) pmax(n, 1e-9) * span
  tally$util[i, , 1] <<- busy_fr / cap(S$fitting_rooms)
  tally$util[i, , 2] <<- busy_till / cap(S$cashiers)
  tally$util[i, , 3] <<- ifelse(S$assistants > 0, busy_staff / cap(S$assistants), NA)
  tally$util[i, , 4] <<- tally$refund_s[i, ] / cap(S$cashiers)

  tally$size_req[i, ] <<- today$size_req
  tally$size_fill[i, ] <<- today$size_fill
  tally$wallet[i, , ] <<- array(bin_sum((d$brand[paid] - 1L) * N_SEGMENTS + d$seg[paid], d$sales[paid], N_SEGMENTS * N_BRANDS),
                                c(N_SEGMENTS, N_BRANDS))
  r <- today$returned
  tally$wallet_refunds[i, , ] <<- array(bin_sum((ledger$i[r, "brand"] - 1L) * N_SEGMENTS + mk$hh$segment[ledger$i[r, "hh"]], ledger$m[r, "paid"],
                                                N_SEGMENTS * N_BRANDS), c(N_SEGMENTS, N_BRANDS))
  # Time in store: shopping visits to a store.
  instore <- ended & floor
  mins <- (d$gone[instore] - d$arrive[instore]) / 60
  bin <- pmin(46L, as.integer(mins %/% 2) + 1L)
  bought <- paid[instore]
  tally$dwell[i, , ] <<- rbind(tabulate(bin[bought], 46), tabulate(bin[!bought], 46))
  tally$dwell_stats[i, ] <<- if (length(mins)) c(length(mins), sum(mins), sum(mins^2), min(mins), max(mins)) else c(0, 0, 0, Inf, -Inf)
  on_hand <- stock$rack + stock$room + stock$go_back
  tally$stock[i, , ] <<- by_category(on_hand)

  # Households as buyers, with today's purchases so far (end_day has
  # already applied them to mk at closing; applying them again changes
  # nothing).
  last <- mk$last_brand; last[d$hh[paid]] <- d$brand[paid]
  cust <- mk$customer; cust[cbind(d$hh[paid], d$brand[paid])] <- TRUE
  n <- mk$hh$n
  tally$customers[i, ] <<- tabulate(last + 1L, N_BRANDS + 1L)
  ours_any <- .rowSums(cust[, OURS_B, drop = FALSE], n, sum(OURS_B)) > 0
  rivals_any <- .rowSums(cust[, !OURS_B, drop = FALSE], n, sum(!OURS_B)) > 0
  tally$ever[i, ] <<- c(.colSums(cust, n, N_BRANDS), sum(!ours_any & rivals_any))
  # Households, not visits: one that bought ours anywhere counts as ours,
  # one that bought only elsewhere as another.
  ours_h <- unique(d$hh[paid & OURS_B[d$brand]])
  other_h <- setdiff(unique(d$hh[paid]), ours_h)
  ours <- length(ours_h); other <- length(other_h)
  tally$share[i, ] <<- c(ours, other, sum(tally$in_market[i, ]) - ours - other)
  # Outings, and the visits they made: destinations (the store that drew the
  # outing), follow-on visits (made by a shopper already out), the outings
  # and their ends, unique shoppers, purchases (paid visits) and parking.
  tally_outings(i, t)
  tally$late[i] <<- d$late
  tally$at <<- c(day = day, clock = if (is.finite(t)) t else Inf)
}

MAX_SEASON_STOPS <- 8L                 # outings with this many stops or more are counted together

tally_outings <- function(i, t) {
  floor_v <- !d$online & !d$ret & d$arrive <= t
  tally$dest_visits[i, ] <<- tabulate(d$store[floor_v & d$stop == 1L], N_STORES)
  tally$next_visits[i, ] <<- tabulate(d$store[floor_v & d$stop > 1L], N_STORES)
  tally$follow_on[i, ] <<- tabulate(d$bin[floor_v & d$stop > 1L], AREA_BINS)
  tally$drawn[i, ] <<- today$dest %||% numeric(N_STORES)
  tally$shoppers[i] <<- length(unique(d$hh[floor_v]))
  tally$purchases[i] <<- sum(floor_v & d$outcome == 1L)
  if (is.null(og) || !og$n) return(invisible())
  home <- !is.na(og$t_home) & og$t_home <= t
  tally$outings[i, ] <<- tabulate(og$ended[home], length(OUTING_ENDS))
  went <- home & !is.na(og$t_depart) & og$t_depart < og$t_home
  tally$outing_mode[i, ] <<- tabulate(og$mode[went], 2L)
  sh <- home & og$kind == OG_SHOP
  tally$stops[i, ] <<- tabulate(pmin(og$n_visits[sh], MAX_SEASON_STOPS - 1L) + 1L, MAX_SEASON_STOPS)
  if (N_FAC) {
    m <- pk$m[seq_len(pk$n), , drop = FALSE]
    tally$parked[i, seq_len(N_FAC)] <<- tabulate(m[m[, "t_in"] <= t, "fac"], N_FAC)
    tally$no_space[i, seq_len(N_FAC)] <<- tabulate(og$fails, N_FAC)
    tally$peak[i, seq_len(N_FAC)] <<- vapply(seq_len(N_FAC), function(f) {
      x <- m[m[, "fac"] == f & m[, "t_in"] <= t, , drop = FALSE]
      if (!nrow(x)) return(0)
      ev <- c(x[, "t_in"], x[, "t_out"]); dl <- c(rep(1, nrow(x)), rep(-1, nrow(x)))
      o <- order(ev, dl)                                  # a car leaving at the moment another arrives frees its space first
      max(cumsum(dl[o]))
    }, 0)
  }
}

# ---- Sums over the season ----------------------------------------------------------

season_done <- function() isTRUE(season_over)
# Days finished, and the days with a row so far: those and, while it runs, today.
days_complete <- function() min(day - (!season_done()), SEASON_DAYS)
days_so_far <- function() seq_len(days_complete() + (!season_done() && clock > 0))

# Sums over a set of days and every area: sales by outlet (stores first,
# then each brand's online store), and so on.
store_sum <- function(what, days = days_so_far()) {
  x <- tally[[what]][days, , , drop = FALSE]
  colSums(colSums(x, dims = 1), dims = 1)
}

# A tally's row for the latest day so far (NULL before the first).
last_row <- function(what, dd = days_so_far()) if (length(dd)) tally[[what]][max(dd), ] else NULL

# A vector by store, or by outlet, summed by brand.
brand_of_stores <- function(v) bin_sum(OUTLET_BRAND[seq_along(v)], v, N_BRANDS)

# Every visit of the season, compactly (day, household, store (0: online),
# outcome (OUT_RETURNED: a trip to return items), brand, and what was paid),
# for a household's history and the export.
season_log_add <- function() {
  k <- d$v
  if (!k) return(invisible())
  n <- season_log$n
  cap <- dim(season_log$m)[1L]
  if (n + k > cap) {
    grow <- max(k, cap)
    season_log$m <<- rbind(season_log$m, matrix(0L, grow, 5))
    season_log$sales <<- c(season_log$sales, numeric(grow))
  }
  i <- n + seq_len(k)
  season_log$m[i, ] <<- cbind(day, d$hh, d$store, d$outcome, d$brand)
  season_log$sales[i] <<- d$sales
  season_log$n <<- n + k
}

vlog_season_rows <- function(h) {
  i <- which(season_log$m[seq_len(season_log$n), 2] == h)
  cbind(season_log$m[i, , drop = FALSE], season_log$sales[i])          # day, household, store, outcome, brand, sales
}

