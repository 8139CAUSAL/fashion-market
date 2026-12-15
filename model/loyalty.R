# Loyalty tiers: each brand has its own ladder (in the default world: no
# loyalty, low, mid, high), and every household stands on a rung of every
# brand's ladder. A tier with a brand changes how the household weighs that
# brand's stores: its pull, how much price matters there, how long a bad
# visit is remembered, how far the household will travel to it, and how it
# responds to the brand's offers.
#
# Starting shares use preferences and relative income. They provide a
# floor until the first full 91 days of observed purchases and refunds.
# Thereafter status can move either way each evening, across run boundaries.

TIER_N <- NULL
TIER_COLS <- c("share", "spend", "pull", "price", "memory", "radius", "offers")
TIER_MOVES <- c("moved up", "kept", "not re-qualified yet")

tiers_install <- function(brands) {
  B <- length(brands); K <- MAX_TIERS
  TIER_N <<- vapply(brands, function(b) length(b$loyalty$tiers), 0L)
  TIER_IDS <<- lapply(brands, function(b) vapply(b$loyalty$tiers, `[[`, "", "id"))
  TIER_NAMES <<- lapply(brands, function(b) vapply(b$loyalty$tiers, `[[`, "", "name"))
  tab <- function(col, fill) {
    m <- matrix(fill, B, K)
    for (b in seq_len(B)) m[b, seq_len(TIER_N[b])] <- vapply(brands[[b]]$loyalty$tiers, function(t) as.numeric(t[[col]]), 0)
    m
  }
  TIER_SHARE <<- tab("share", 0); TIER_SPEND <<- tab("spend", Inf); TIER_PULL <<- tab("pull", 0); TIER_PRICE <<- tab("price", 1)
  TIER_MEMORY <<- tab("memory", 1); TIER_RADIUS <<- tab("radius", 1); TIER_OFFERS <<- tab("offers", 1)
}

# Rank the combined preference and income scores once, at series start.
initial_tiers <- function(taste) {
  n <- dim(taste)[1L]
  out <- matrix(1L, n, N_BRANDS)
  for (b in seq_len(N_BRANDS)) {
    k <- TIER_N[b]
    top <- cumsum(rev(TIER_SHARE[b, seq_len(k)]))            # share of households at or above each tier, from the top
    place <- integer(n); place[order(-taste[, b])] <- seq_len(n)
    from_top <- findInterval((place - 0.5) / n, c(0, top[-k]))  # 1: the top tier
    out[, b] <- k + 1L - from_top
  }
  out
}

# The tier earned by trailing net spend with brand b.
spend_tier <- function(spend, b) findInterval(pmax(0, round(spend, 10)), TIER_SPEND[b, seq_len(TIER_N[b])])

# The live 91-day total includes today's postings and excludes the day
# that will roll off this evening, without changing the simulation.
season_spend <- function(rd = report_day()) {
  sp <- mk$spend
  if (rd$day > mk$spend_day) {
    old <- mk$qualifying[[(series_day(rd$day) - 1L) %% LOYALTY_DAYS + 1L]]
    if (length(old$key)) sp[old$key] <- sp[old$key] - old$value
    paid <- which(rd$d$outcome == 1L)
    if (length(paid)) {
      add <- rowsum(rd$d$sales[paid], (rd$d$brand[paid] - 1L) * mk$hh$n + rd$d$hh[paid])
      k <- as.integer(rownames(add))
      hb <- cbind((k - 1L) %% mk$hh$n + 1L, (k - 1L) %/% mk$hh$n + 1L)
      sp[hb] <- sp[hb] + add[, 1]
    }
    rf <- refunds_today(rd$today$returned)
    if (length(rf$hh)) sp[cbind(rf$hh, rf$brand)] <- sp[cbind(rf$hh, rf$brand)] - rf$refund
  }
  sp
}

# Store only nonzero household/brand changes. The ring expires a day
# even if nobody visited today. Refunds count when posted.
tiers_evening <- function(rf = refunds_today()) {
  i <- (series_day() - 1L) %% LOYALTY_DAYS + 1L
  old <- mk$qualifying[[i]]
  if (length(old$key)) mk$spend[old$key] <<- mk$spend[old$key] - old$value
  paid <- which(d$outcome == 1L)
  key <- c(d$hh[paid], rf$hh) + (c(d$brand[paid], rf$brand) - 1L) * mk$hh$n
  value <- numeric()
  if (length(key)) {
    changes <- rowsum(c(d$sales[paid], -rf$refund), key)
    key <- as.integer(rownames(changes))
    value <- as.numeric(changes)
    mk$spend[key] <<- mk$spend[key] + value
  }
  mk$qualifying[[i]] <<- list(day=series_day(), key=key, value=value)
  mk$spend_day <<- day
  for (b in seq_len(N_BRANDS)) {
    tier <- spend_tier(mk$spend[, b], b)
    if (series_day() < LOYALTY_DAYS) tier <- pmax(tier, mk$tier0[, b])
    mk$tier[, b] <<- tier
  }
}

# Compare the initial tier with the tier earned from the rolling balance.
# A shortfall means a downgrade once the initial floor has expired.
tier_moves <- function(b, spend = season_spend()[, b]) {
  K <- TIER_N[b]
  start <- mk$tier0[, b]
  reached <- spend_tier(spend, b)
  move <- ifelse(reached > start, 1L, ifelse(reached == start, 2L, 3L))
  list(start = start, reached = reached, move = move,
       matrix = matrix(tabulate((start - 1L) * K + reached, K * K), K, K, byrow = TRUE))
}

# Current tier, rolling balance and distance to the next threshold.
tier_outlook <- function(h, b) {
  k <- mk$tier[h, b]; k0 <- mk$tier0[h, b]
  spend <- season_spend()[h, b]
  nxt <- if (k < TIER_N[b]) k + 1L else NA_integer_
  list(tier = k, name = TIER_NAMES[[b]][k], top = k >= TIER_N[b], bottom = k <= 1L, spend = spend,
       next_name = if (is.na(nxt)) NULL else TIER_NAMES[[b]][nxt], to_next = if (is.na(nxt)) NA else TIER_SPEND[b, nxt] - spend,
       started = TIER_NAMES[[b]][k0], keep_spend = TIER_SPEND[b, k0], requalified = spend >= TIER_SPEND[b, k0],
       move = TIER_MOVES[if (spend_tier(spend, b) > k0) 1L else if (spend >= TIER_SPEND[b, k0]) 2L else 3L])
}
