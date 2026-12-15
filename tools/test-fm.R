#!/usr/bin/env Rscript
# Tests use temporary worlds only. Run from any directory.
script <- normalizePath(sub("^--file=", "", grep("^--file=",commandArgs(),value=TRUE)[1]))
root <- dirname(dirname(script))
setwd(root)
source("tools/fm.R")
fm_load(root)
for (path in list.files("tools/fm", pattern="[.]R$", full.names=TRUE)) source(path)
base_world <- world_read("worlds/default.world.json")
test_calendar <- function(w) {
  fm_validate(world_check(w))
  cal <- fm_calendar(w)
  stopifnot(identical(names(cal), c("day","week","weekday","brand","kind","id","name")),
            all(diff(cal$day)>=0),all(cal$weekday==DAYS[dow_of(cal$day)]))
  expected <- 0L
  check_rows <- function(kind, entry, days, brand="") {
    x <- cal[cal$kind==kind & cal$id==entry$id & cal$brand==brand,]
    stopifnot(identical(as.integer(x$day),as.integer(days)), all(x$name==entry$name))
    expected <<- expected + length(days)
  }
  check_rows("season_launch",list(id="season_launch", name="Season launch"),seq_len(min(14,w$season_days)))
  for(e in w$demand_events) check_rows("demand_event",e,which(demand_multipliers(list(e),w$season_days)!=1))
  for (b in w$brands) {
    for (p in b$range) check_rows("drop",p,p$day,b$name)
    kinds <- c(promotions="promotion",offers="offer",markdowns="markdown",replenishment="replenishment")
    for (key in names(kinds)) for (e in b$calendar[[key]]) {
      days <- e$from:e$to
      if (length(e$weekdays)) days <- days[DAYS[(days-1)%%7+1] %in% unlist(e$weekdays)]
      check_rows(kinds[[key]],e,days,b$name)
    }
  }
  stopifnot(nrow(cal)==expected)
  print(table(cal$kind))
}
promo <- function(on,days,items) list(id=on,name=paste("Special,",on),on=on,items=items,
  from=min(days),to=max(days),depth=0.25,tiers=list("none","low","mid","high"),areas=list())
configured <- base_world
configured$brands[[1]]$calendar$promotions <- list(promo("range",1:2,list()),
  promo("categories",3:5,list("denim")),promo("products",8:11,list("slim_jeans")))
configured$brands[[1]]$calendar$offers[[1]]$name <- 'A "custom" invitation'
configured$brands[[1]]$calendar$offers[[1]]$holdout <- 0.32
test_calendar(base_world)
test_calendar(configured)
stopifnot(nrow(fm_events(base_world))==base_world$season_days)

# A hand-sized stream tests journey boundaries independently of the ad draw.
test_paths <- function() {
  world_install(configured)
  dir <- tempfile()
  dir.create(dir)
  on.exit(unlink(dir,recursive=TRUE))
  paths <- fm_paths(dir)
  # Use only the first offer, on day 8. A held-out household and a sister
  # purchase must never turn that offer into a conversion.
  setup()
  ofr$members[[1]] <<- 1:3
  ofr$sent[[1]] <<- c(TRUE,TRUE,FALSE)
  for (i in seq_len(SEASON_DAYS)) {
    hits <- vector("list",N_BRANDS*N_CHANNELS)
    if (i==1) hits[[1]] <- 1:3
    if (i==2) hits[[N_BRANDS+1L]] <- 1:2
    if (i==10) hits[[1]] <- 1L
    buyers <- if (i==8) c(1L,1L,2L,4L) else if (i==11) 1L else integer()
    v <- list(hh=buyers,brand=if (i==8) c(1L,1L,2L,1L) else rep(1L,length(buyers)),
              outcome=rep(1L,length(buyers)),ret=rep(FALSE,length(buyers)),outcome_at=rev(seq_along(buyers)))
    paths$record(list(day=i,d=v,today=list(ad_hits=hits)))
  }
  paths$finish()
  x <- read.csv(file.path(dir,"exposures.csv"))
  a <- x[x$household_id==1,]
  stopifnot(identical(a$channel,c("brand_display","paid_social","email_offer","brand_display")),
    identical(a$conversion_visit_id,c(2L,2L,2L,1L)),length(unique(a$journey_id))==2L,
    all(x$conversion[x$household_id!=1]==0),!any(x$household_id==4),
    !any(x$household_id==3 & x$phase=="offer"),sum(x$phase=="offer")==2)
  cat("Journey order, repeat purchases, holdout and non-converters passed\n")
}
test_paths()

source("tools/fm-reconcile.R")
simulate <- function(w,stores=TRUE,customers=TRUE,exposures=TRUE) {
  fm_validate(world_check(w))
  dir <- tempfile()
  dir.create(dir)
  a <- list(stores=stores,customers=customers,exposures=exposures,start=fm_time())
  fm_simulate(a,list(world=w,text=world_text(w)),dir)
  dir
}
check_mutations <- function(dir) {
  for (kind in c("cent","duplicate")) {
    msg <- tryCatch({check_exports(dir,kind); ""},error=conditionMessage)
    stopifnot(grepl(if (kind=="cent") "net_sales expected" else "Duplicate event ID",msg,fixed=TRUE))
    cat("Detected",kind,"error:",msg,"\n")
  }
}
sample_world <- configured
sample_world$macro$households <- 500L
sample_world$ad_mode <- "discrete"
out <- simulate(sample_world)
check_exports(out)
check_mutations(out)

# Small valid world for exhaustive option checks. The full calendar is
# covered above. Keep the same products, geography, offers and online mix.
short_world <- function() {
  w <- base_world
  w$season_days <- 7L
  w$macro$households <- 500L
  w$demand_events <- list()
  w$brands <- lapply(w$brands,function(b) {
    b$range <- lapply(b$range,function(p) {p$day <- 1L; p})
    b$calendar <- list(promotions=list(),offers=list(),replenishment=list(),markdowns=list())
    b$marketing$flights <- list()
    b
  })
  offer <- configured$brands[[1]]$calendar$offers[[1]]
  offer$from <- 1L
  offer$to <- 4L
  w$brands[[1]]$calendar$offers <- list(offer)
  w$brands[[1]]$calendar$promotions <- list(promo("range",1:4,list()))
  w$brands[[1]]$calendar$markdowns <- list(markdown_entry("cut","Early sale",1,1,depth=0.2))
  w$brands[[1]]$pricing$promos_on_markdowns <- TRUE
  w
}

check_flags <- function(w) {
  files <- c("export.csv","stores.csv","transactions.csv","exposures.csv")
  hashes <- list()
  for (mask in 0:7) {
    flags <- as.logical(intToBits(mask)[1:3])
    dir <- simulate(w,flags[1],flags[2],flags[3])
    # Optional recording must leave the entire next starting state intact.
    checkpoint <- fm_sha(file.path(dir,"checkpoint.fmstate"))
    if (!mask) first_checkpoint <- checkpoint
    stopifnot(identical(checkpoint,first_checkpoint))
    state <- digest::digest(list(.Random.seed,ledger$i,ledger$m,ledger$due,stock,ofr,mk$tier,tally))
    if (!mask) reference <- state
    stopifnot(identical(state,reference))
    stopifnot(identical(file.exists(file.path(dir,files)),c(TRUE,flags)))
    for (f in files[c(TRUE,flags)]) {
      sha <- fm_sha(file.path(dir,f))
      if (!is.null(hashes[[f]])) stopifnot(hashes[[f]]==sha)
      hashes[[f]] <- sha
    }
    if (mask==7) {
      check_exports(dir)
      e <- read.csv(file.path(dir,"exposures.csv"))
      sent <- ofr$members[[1]][ofr$sent[[1]]]
      stopifnot(identical(e$household_id[e$phase=="offer"],sent))
      if (!identical(w$ad_mode,"discrete")) stopifnot(all(e$phase=="offer"))
    }
  }
  cat("All eight flag combinations passed in",w$ad_mode %||% "pressure","mode\n")
  hashes
}

check_cases <- function() {
  w <- short_world()
  a <- check_flags(w)
  w$ad_mode <- "discrete"
  b <- check_flags(w)
  stopifnot(a$export.csv!=b$export.csv)
  # Holds in all runs of this fixture, independently of the recording flags.
  L <- ledger_view()
  stopifnot(any(L$md>0 & L$off>0 & L$offer>0),any(L$returned),any(tally$next_visits>0))
  w$macro$households <- 5000L
  dir <- simulate(w)
  check_exports(dir)
  L <- ledger_view()
  stopifnot(any(L$returned & L$online & L$ret_store>0),any(L$returned & L$fate==FATE_WRITE_OFF),
            any(L$returned & L$ret_day>L$day+1))
  basket <- paste(L$day,ledger$sale_visit)
  stopifnot(length(intersect(basket[L$returned],basket[!L$returned]))>0)
  # Traffic depends on the actual geographic flight and segment response.
  w$brands[[1]]$marketing$daily_base$paid_social <- 0
  flight <- base_world$brands[[1]]$marketing$flights[[1]]
  flight$from <- flight$to <- 1L
  flight$areas <- list("eastfield")
  w$brands[[1]]$marketing$flights <- list(flight)
  w$segments[[1]]$marketing_response$paid_social <- 0
  fm_validate(world_check(w))
  world_install(w)
  setup()
  before <- .Random.seed
  j <- N_BRANDS+1L
  hits <- today$ad_hits[[j]]
  stopifnot(length(hits)>0,all(AREAS$id[mk$hh$area[hits]]=="eastfield"),all(mk$hh$segment[hits]!=1),
            identical(marketing_contacts(),today$ad_hits),identical(before,.Random.seed))
  memory <- mk$marketing$memory[[j]]
  go()
  stopifnot(!length(today$ad_hits[[j]]),identical(mk$marketing$memory[[j]],memory*CHANNELS[[2]]$decay))
  cat("Area targeting, zero affinity, RNG isolation and decay without new contacts passed\n")
  # Make Fast online-only, retaining all venue and store IDs on the map.
  w <- short_world()
  w$macro$households <- 5000L
  for (k in seq_along(w$stores)) if (w$stores[[k]]$brand=="fast") w$stores[[k]]$brand <- "ours"
  dir <- simulate(w)
  check_exports(dir)
  stopifnot(sum(tally$post_parcels[,match("fast",BRANDS$id)])>0)
  w <- short_world()
  w$ad_mode <- "discrete"
  for(k in seq_along(w$brands)) {
    w$brands[[k]]$calendar$offers <- list()
    w$brands[[k]]$online$on <- FALSE
    for (id in names(w$brands[[k]]$marketing$daily_base)) w$brands[[k]]$marketing$daily_base[[id]] <- 0
  }
  dir <- simulate(w)
  check_exports(dir)
  stopifnot(!sum(tally$marketing),!sum(tally$orders),!nrow(read.csv(file.path(dir,"exposures.csv"))))
  w$marketing_channels <- list()
  for(k in seq_along(w$brands)) w$brands[[k]]$marketing$daily_base <- list()
  for(k in seq_along(w$segments)) w$segments[[k]]$marketing_response <- list()
  for(mode in c("discrete","pressure")) {
    w$ad_mode <- mode
    dir <- simulate(w)
    check_exports(dir)
    stopifnot(ncol(read.csv(file.path(dir,"export.csv")))==29)
  }
  w <- short_world()
  w$ad_mode <- "discrete"
  for(k in seq_along(w$segments)) w$segments[[k]]$shop <- 0
  dir <- simulate(w)
  check_exports(dir)
  e <- read.csv(file.path(dir,"exposures.csv"))
  stopifnot(nrow(e)>0,all(e$conversion==0),sum(tally$visits)==0)
  w$macro$households <- 0L
  dir <- simulate(w)
  check_exports(dir)
  stopifnot(!nrow(read.csv(file.path(dir,"exposures.csv"))))
  if ("--full" %in% commandArgs(TRUE)) {
    dir <- simulate(base_world)
    check_exports(dir)
    snapshot <- read_checkpoint(file.path(dir,"checkpoint.fmstate"))
    check_series(snapshot,base_world)
    stopifnot(snapshot$elapsed==base_world$season_days, length(snapshot$balances)==24000L)
    setup(parent=snapshot)
    stopifnot(series_day()==92L, all(opening_products[PROD_OK]), all(today$offer_cost==0))
    cat("Full default checkpoint restored on series day 92\n")
  }
}
check_cases()

# Exercise the installed entry point, real child processes and on-disk hashes.
check_cli <- function() {
  tmp <- tempfile("fm cli ")
  dir.create(tmp)
  on.exit(unlink(tmp,recursive=TRUE))
  cmd <- function(...,status=0L,expected=NULL) {
    output <- suppressWarnings(system2("bin/fm",shQuote(c(...)),stdout=TRUE,stderr=TRUE))
    code <- attr(output,"status") %||% 0L
    if (code!=status || (!is.null(expected) && !any(grepl(expected,output,fixed=TRUE))))
      stop(paste(output,collapse="\n"))
  }
  write_plan <- function(x) {
    f <- tempfile(tmpdir=tmp,fileext=".json")
    jsonlite::write_json(x,f,auto_unbox=TRUE)
    f
  }
  world <- file.path(tmp,"week.json")
  fm_write(world_text(short_world()),world)
  cmd("check","worlds/default.world.json",expected="OK")
  cmd("check","worlds/strip_mall.world.json",expected="OK")
  cmd("check","tools/fixtures/v11-default.world.json",expected="Every segment responds")
  cmd("schema",expected="ad_modes")
  cmd("events","worlds/default.world.json",expected='3,1,"Wed",1.3,1.3')
  cmd("calendar",world,expected='"Special, range"')
  patch <- file.path(tmp,"change.R")
  built <- file.path(tmp,"changed.json")
  writeLines("W$macro$households <- 5000L",patch)
  cmd("build",world,patch,"-o",built)
  cmd("diff",world,built,expected="macro.households")
  writeLines("W$macro$households <- 60001L",patch)
  cmd("build",world,patch,"-o",built,status=2L,expected="macro.households")
  stopifnot(fm_parse(built)$macro$households==5000L)
  dirs <- file.path(tmp,c("first","second"))
  batch <- write_plan(list(runs=list(list(world=world,seed=101L,out=dirs[1],stores=TRUE),
                                     list(world=world,seed=102L,out=dirs[2],exposures=TRUE))))
  cmd("batch",batch,"--jobs","2")
  inputs <- lapply(dirs,fm_manifest)
  stopifnot(identical(vapply(inputs,function(m) m$seed,0L),101:102),
            file.exists(file.path(dirs[1],"stores.csv")),file.exists(file.path(dirs[2],"exposures.csv")))
  cmd("batch",batch,"--jobs","1",expected="Verified existing run")
  stopifnot(identical(inputs,lapply(dirs,fm_manifest)))
  exports <- file.path(dirs,"export.csv")
  cmd("compare",exports[1],exports[1],expected="Equal")
  cmd("compare",exports[1],exports[2],status=1L,expected="net_sales")
  dest <- file.path(tmp,"series")
  plan <- list(start="2025-01-06",runs=as.list(dirs))
  good <- write_plan(plan)
  cmd("stitch",good,"--out",dest)
  m <- fm_manifest(dest)
  stopifnot(identical(m$inputs,inputs),identical(m$plan,plan))
  for (file in c("calendar.csv","export.csv")) {
    f <- file.path(dest,file)
    rows <- read.csv(f)
    stopifnot(identical(fm_sha(f),m$sha256[[file]]),all(rows$t==rows$day+7L*(rows$run-1L)),
              all(as.Date(rows$date)==as.Date(plan$start)+rows$t-1L),
              all(rows$weekday==DAYS[as.integer(format(as.Date(rows$date),"%u"))]))
    body <- readLines(f)[-1L]
    for (i in 1:2) {
      raw <- readLines(file.path(dirs[i],file),warn=FALSE)[-1L]
      stopifnot(identical(sub("^[^,]+,[^,]+,[^,]+,","",body[rows$run==i]),raw))
    }
  }
  bad <- file.path(tmp,"invalid")
  plan$start <- "2025-01-07"
  cmd("stitch",write_plan(plan),"--out",bad,status=3L,expected="Monday")
  cat("\n",file=file.path(dirs[2],"export.csv"),append=TRUE)
  cmd("stitch",good,"--out",bad,status=1L,expected="Incomplete or changed")
  cmd("batch",batch,"--jobs","2",status=1L,expected="differs or is incomplete")
  cmd("run",world,"--out",dirs[2],"--ad-mode","discrete","--force")
  cmd("stitch",good,"--out",bad,status=1L,expected="ad mode")
  stopifnot(!file.exists(bad))
  cat("Verified parallel batch, resume, corruption detection, forced rebuild and exact stitching\n")
}
check_cli()
