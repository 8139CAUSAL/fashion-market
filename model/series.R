# The local plan always runs from day 1. Only a closed boundary advances
# the origin for the next plan. No individual replay mutates its parent.
series_offset <- 0L
series_day <- function(local = day) series_offset + local
series_origin <- function(parent) if (is.null(parent)) 0L else parent$elapsed

# A shorter plan may end the launch early. Extending a later plan cannot
# restart a launch that was disabled or already finished.
launch_end <- function(curve, previous=NULL) {
  last <- if (curve$launch_lift > 0) 7L * curve$launch_weeks else 0L
  if (is.null(previous)) last else min(last,previous)
}

# Household indices are the turtle order of draw_homes(CITY_SEED + 1).
# Include everything that identifies a home or indexes a persistent table.
# In particular, amounts and plans can change, but reordering IDs is unsafe.
series_identity <- function(w) {
  ids <- function(xs) lapply(xs, function(x) x$id)
  mix <- function(a) a[intersect(c("id", "key", "segment_mix", "size_mix"), names(a))]
  m <- w$macro
  world_text(list(city_seed=CITY_SEED,
    map=m[c("households","width","height","patch_m","tiles","area_tiles","wom_m","parking","venues")],
    areas=lapply(c(m$areas,list(m$default_makeup)),mix),
    segments=ids(w$segments), categories=ids(w$categories),
    stores=lapply(w$stores, function(s) s[c("id","brand","x","y")]),
    brands=lapply(w$brands, function(b) list(id=b$id, online=b$online$on, products=ids(b$range),
                                            tiers=ids(b$loyalty$tiers))),
    channels=ids(w$marketing_channels), mode=w$ad_mode %||% "pressure"))
}

check_series <- function(parent, w) {
  if (is.null(parent)) return(invisible())
  if (!identical(parent$format, "fashion-market-state-1") ||
      !is.integer(parent$elapsed) || length(parent$elapsed) != 1L ||
      !isTRUE(parent$elapsed > 0L && parent$elapsed <= .Machine$integer.max - MAX_SEASON_DAYS))
    stop("Invalid checkpoint format or elapsed day")
  if (length(parent$launch_until)!=1L || !parent$launch_until %in% 0:MAX_SEASON_DAYS)
    stop("Invalid checkpoint launch window")
  if (!identical(parent$identity, series_identity(w)))
    stop("Checkpoint does not match this population, map, ordered stores, brands, products, tiers, channels or ad mode")
  h <- parent$households
  n <- as.integer(w$macro$households)
  brands <- length(w$brands)
  channels <- length(w$marketing_channels)
  stores <- length(w$stores)
  valid_matrix <- function(x, rows, cols) identical(dim(x), as.integer(c(rows,cols)))
  products <- max(vapply(w$brands,function(b) length(b$range),0L))
  if (!identical(h$n, n) || !identical(h$id, seq_len(n)) ||
      any(lengths(h[c("tile","bin","area","x","y","segment","size","car","pay_phase","pay_period",
                      "pay_rank","phase_rank","buffer_rank","income_factor")]) != n) ||
      !valid_matrix(h$taste,n,brands) || length(parent$balances)!=n ||
      any(!is.finite(parent$balances)) || any(!h$segment %in% seq_along(w$segments)) ||
      any(!h$size %in% seq_along(SIZES)) ||
      !all(h$tile == tile_of(h$x,h$y,w$macro$patch_m,w$macro$height)))
    stop("Checkpoint household order or dimensions are invalid")
  grid <- macro_grids(w$macro)
  if (any(grid$land[h$tile] != LAND[["homes"]]) || any(grid$area[h$tile] != h$area) ||
      any(h$bin != ifelse(h$area>0L,h$area,length(w$macro$areas)+1L)))
    stop("Checkpoint homes do not match the map")
  r <- parent$relationships
  rel <- c("customer","grudge","tier","tier0","spend")
  cells <- function(k) ceiling(k*w$macro$patch_m/w$macro$wom_m)
  if (!setequal(names(r),c(rel,"last_brand","park_fail","qualifying")) ||
      !all(vapply(r[rel],valid_matrix,TRUE,n,brands)) || length(r$last_brand)!=n ||
      !valid_matrix(r$park_fail,n,max(1L,length(w$macro$parking))) ||
      length(r$qualifying)!=LOYALTY_DAYS || !valid_matrix(parent$fatigue,n,brands) ||
      !valid_matrix(parent$buzz,cells(w$macro$width)*cells(w$macro$height),brands))
    stop("Invalid customer history in checkpoint")
  if (!identical(parent$mode,w$ad_mode %||% "pressure") ||
      length(parent$carry)!=brands*channels*(length(w$macro$areas)+1L) ||
      (parent$mode=="discrete" && (length(parent$memory)!=brands*channels ||
                                   any(lengths(parent$memory)!=n))) ||
      !is.integer(parent$random) || length(parent$random)<2L ||
      length(parent$seed)!=1L || !is.finite(parent$seed))
    stop("Invalid advertising or random state in checkpoint")
  for (o in parent$coupons) {
    a <- o$audience
    if (!o$brand %in% seq_len(brands) || !paste(w$brands[[o$brand]]$id,o$terms$id,sep=":") %in% parent$sent ||
        o$terms$from>0L || o$terms$to<1L || any(!a$members %in% seq_len(n)) ||
        length(a$slot)!=n || anyDuplicated(a$members) ||
        any(lengths(a[setdiff(coupon_fields,"slot")])!=length(a$members)) ||
        any(a$slot[a$members]!=seq_along(a$members)))
      stop("Invalid offer audience in checkpoint")
  }
  tr <- parent$stock$transit
  if (!all(vapply(parent[c("launched","landed","markdown","marked_on","pop")],
                  valid_matrix,TRUE,brands,products)) ||
      !valid_matrix(parent$stock$refund_value,brands,products) ||
      !valid_matrix(parent$stock$rack,stores,products*N_SIZES) ||
      !valid_matrix(parent$stock$dc,brands,products*N_SIZES) ||
      any(lengths(tr)!=length(tr$day)) || any(tr$day<1 | tr$day>MAX_LEAD_DAYS) ||
      any(!tr$store %in% seq_len(stores)))
    stop("Invalid inventory in checkpoint")
  x <- parent$sales
  count <- length(x$line)
  if (!valid_matrix(x$i,count,length(LEDGER_INT)) || !valid_matrix(x$m,count,length(LEDGER_NUM)) ||
      any(lengths(x[c("visit","tier","until","offer")])!=count) || anyDuplicated(x$line) ||
      any(x$line<1 | x$line>x$last) || any(!x$i[,"hh"] %in% seq_len(n)) ||
      any(!x$i[,"brand"] %in% seq_len(brands)))
    stop("Invalid outstanding sales in checkpoint")
  invisible()
}

# A boundary contains plain data, never the R session, live code, turtles,
# reports, queues or the next plan. Store only primitive vectors and lists.
# A length-delimited, gzip-compressed format keeps doubles and RNG integers
# exact in both webR and native R without deserializing arbitrary R objects.
STATE_TYPES <- c("NULL","list","logical","integer","double","character")

write_checkpoint <- function(path, state = end_state()) {
  force(state)
  con <- gzfile(path, "wb", compression=3)
  on.exit(close(con))
  put <- function(x) {
    type <- match(typeof(x), STATE_TYPES)
    if (is.na(type) || is.object(x)) stop("Unsupported checkpoint field")
    shape <- dim(x)
    writeBin(c(type,length(x),length(shape),shape,as.integer(!is.null(names(x)))), con, endian="little")
    if (!is.null(names(x))) writeBin(enc2utf8(names(x)), con)
    if (is.list(x)) {
      for (item in x) put(item)
    } else if (length(x)) {
      attributes(x) <- NULL
      if (is.character(x)) {
        x <- enc2utf8(x)
        # readBin(character) truncates individual strings at 10,000 bytes.
        if (length(x)==1L) {
          bytes <- charToRaw(x)
          writeBin(length(bytes),con,endian="little")
          writeBin(bytes,con)
          return(invisible())
        }
      }
      writeBin(x, con, endian="little")
    }
  }
  writeBin(charToRaw("FMSTATE1"), con)
  put(state)
  writeBin(charToRaw("END1"), con)
  invisible(TRUE)
}

read_checkpoint <- function(path) {
  con <- gzfile(path, "rb")
  on.exit(close(con))
  invalid <- function() stop("Invalid or incomplete Fashion Market checkpoint")
  take <- function(type,n) {
    x <- readBin(con,type,n=n,endian="little")
    if (length(x)!=n) invalid()
    x
  }
  get_value <- function(depth=0L) {
    h <- take("integer",3L)
    if (anyNA(h) || depth>20L || !h[1] %in% seq_along(STATE_TYPES) ||
        h[2]<0 || h[2]>100000000L || !h[3] %in% 0:4) invalid()
    type <- STATE_TYPES[h[1]]
    n <- h[2]
    shape <- take("integer",h[3])
    if (length(shape) && (anyNA(shape) || any(shape<0) || prod(shape)!=n)) invalid()
    named <- take("integer",1L)
    if (!named %in% 0:1 || ((type %in% c("list","character") || named==1L) && n>1000000L)) invalid()
    keys <- if (named) take("character",n)
    if (type=="NULL") return(NULL)
    x <- if (type=="list") {
      lapply(seq_len(n),function(i) get_value(depth+1L))
    } else if (type=="character" && n==1L) {
      len <- take("integer",1L)
      if (is.na(len) || len<0L || len>50000000L) invalid()
      value <- rawToChar(take("raw",len))
      Encoding(value) <- "UTF-8"
      value
    } else take(type,n)
    if (length(shape)) dim(x) <- shape
    if (named) names(x) <- keys
    x
  }
  if (!identical(take("raw",8L),charToRaw("FMSTATE1"))) invalid()
  state <- get_value()
  if (!is.list(state) || !is.matrix(state$sales$i) || !is.matrix(state$sales$m) ||
      ncol(state$sales$i)!=length(LEDGER_INT) || ncol(state$sales$m)!=length(LEDGER_NUM)) invalid()
  colnames(state$sales$i) <- LEDGER_INT
  colnames(state$sales$m) <- LEDGER_NUM
  if (!identical(take("raw",4L),charToRaw("END1")) || length(readBin(con,"raw",1L))) invalid()
  state
}

# Retain the outcome of the original return draw, including due dates
# outside this run. Rebase dates to the next plan (day 0 is yesterday).
open_sales <- function() {
  ids <- seq_len(ledger$n)
  i <- ledger$i[ids,,drop=FALSE]
  until <- ledger$until[ids]
  keep <- which(i[,"ret_day"]==0L & (until > day | i[,"in_hand"] > day | i[,"due"] > day))
  i <- i[keep,,drop=FALSE]
  for (k in c("day","in_hand")) i[,k] <- i[,k] - day
  i[,"due"] <- as.integer(pmax(0L,i[,"due"] - day))
  # Local offer row numbers are not stable in a future calendar.
  offer <- rep("",length(keep))
  used <- which(i[,"offer"]>0L)
  offer[used] <- offer_keys[ i[used,"offer"] ]
  i[,"offer"] <- 0L
  list(i=i, m=ledger$m[keep,,drop=FALSE], until=until[keep]-day,
       offer=offer, visit=ledger$sale_visit[keep], tier=ledger$sale_tier[keep],
       line=ledger_line(keep), last=ledger$last_id + ledger$n - ledger$prior)
}

restore_sales <- function(x) {
  n <- nrow(x$i)
  ledger$prior <<- ledger$n <<- n
  ledger$last_id <<- x$last
  ledger$old_ids <<- x$line
  ledger$today <<- n + 1L
  if (!n) return(invisible())
  x$i[,"offer"] <- match(x$offer,offer_keys,nomatch=0L)
  ledger$i <<- x$i
  ledger$m <<- x$m
  ledger$sale_visit <<- x$visit
  ledger$sale_tier <<- x$tier
  ledger$until <<- x$until
  due <- x$i[,"due"]
  for (k in unique(due[due>0L & due<=SEASON_DAYS])) ledger$due[[k]] <<- which(due==k)
}

ledger_line <- function(i) {
  id <- ledger$last_id + (i-ledger$prior)
  old <- !is.na(i) & i<=ledger$prior
  id[old] <- ledger$old_ids[i[old]]
  id
}

# Offer IDs identify sends within a brand and series. Unexpired offers
# retain their terms and audience even when removed from the next plan.
coupon_fields <- c("members","sent","used","tier","shop","util","slot")
open_coupons <- function() {
  lapply(which(ofr$drawn & OFFERS$to > day),function(k) {
    terms <- offer_terms[[k]]
    terms$from <- terms$from - day
    terms$to <- terms$to - day
    list(brand=OFFERS$brand[k],terms=terms,
         audience=lapply(ofr[coupon_fields],function(v) v[[k]]))
  })
}

resume_offers <- function(parent) {
  already_sent <<- parent$sent %||% character()
  brands <- WORLD$brands
  active <- parent$coupons
  for (b in seq_along(brands)) {
    cal <- brands[[b]]$calendar
    remaining <- Filter(function(o) !paste(brands[[b]]$id,o$id,sep=":") %in% already_sent,cal$offers)
    held <- Filter(function(o) o$brand==b,active)
    brands[[b]]$calendar$offers <- c(lapply(held,`[[`,"terms"),remaining)
  }
  offers_install(brands,WORLD)
  offer_terms <<- unlist(lapply(brands,function(b) b$calendar$offers),recursive=FALSE)
  offer_keys <<- if (nrow(OFFERS)) paste(BRANDS$id[OFFERS$brand],OFFERS$id,sep=":") else character()
  init_offers()
  if (!is.null(parent)) mk$fatigue <<- parent$fatigue
  for (o in active) {
    k <- match(paste(BRANDS$id[o$brand],o$terms$id,sep=":"),offer_keys)
    ofr$drawn[k] <<- TRUE
    for (field in coupon_fields) ofr[[field]][k] <<- list(o$audience[[field]])
  }
}

end_state <- function() {
  if (!season_over || day!=SEASON_DAYS || days_complete()!=day)
    stop("Finish the run before exporting a checkpoint")
  h <- mk$hh
  h$agents <- NULL
  # Save future deliveries, not an entire run's booking calendar.
  inventory <- stock
  inventory$transit$day <- inventory$transit$day - day
  inventory$booked <- NULL
  list(format="fashion-market-state-1", identity=series_identity(WORLD),
       elapsed=series_day(), launch_until=launch_until, mode=WORLD$ad_mode %||% "pressure", seed=P$seed, random=get(".Random.seed",envir=globalenv()),
       households=h, balances=mk$budget_left,
       relationships=mk[c("customer","last_brand","grudge","park_fail","tier","tier0","spend","qualifying")],
       buzz=matrix(of(world=mk$wom,agents=patches(mk$wom),var=BRANDS$id),ncol=N_BRANDS),
       memory=mk$marketing$memory,
       carry=as.vector(MARKETING$carry[,,,day,drop=FALSE]),
       stock=inventory, launched=launched, landed=ifelse(launched,PROD_DAY-day,NO_DAY),
       pop=pop, markdown=markdown, marked_on=marked_on-day,
       fatigue=mk$fatigue, sent=union(already_sent,offer_keys[ofr$drawn]),
       coupons=open_coupons(), sales=open_sales())
}

restore_boundary <- function(parent) {
  h <- mk$hh
  mk$budget_left <<- pmin(parent$balances,h$wallet_cap)
  for (k in names(parent$relationships)) mk[[k]] <<- parent$relationships[[k]]
  colnames(parent$buzz) <- BRANDS$id
  mk$wom <<- NLset(world=mk$wom, agents=patches(mk$wom), var=BRANDS$id, val=parent$buzz)
  mk$marketing <<- list(memory=parent$memory)
  opening_products <<- launched <<- parent$launched
  pop <<- parent$pop
  markdown <<- parent$markdown
  marked_on <<- parent$marked_on
  PROD_DAY[launched] <<- parent$landed[launched]
  PROD_WEEK[launched] <<- 1L
  stock <<- parent$stock
  stock$booked <<- matrix(FALSE,SEASON_DAYS+MAX_LEAD_DAYS+1L,N_STORES)
  tr <- stock$transit
  if (length(tr$day)) stock$booked[cbind(tr$day,tr$store)] <<- TRUE
  restore_sales(parent$sales)
  assign(".Random.seed",parent$random,envir=globalenv())
}
