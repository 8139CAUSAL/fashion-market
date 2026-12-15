#!/usr/bin/env Rscript
# Short runs with obligations spanning the boundary. Run from repository root.
source("tools/fm.R")
fm_load(".")
for (f in list.files("tools/fm",pattern="[.]R$",full.names=TRUE)) source(f)
world <- world_defaults(world_read("worlds/default.world.json"))
fixture <- function(mode="discrete") {
  w <- world
  w$ad_mode <- mode
  w$season_days <- 7L
  w$macro$households <- 500L
  w$demand_events <- list()
  w$brands <- lapply(w$brands, function(b) {
    b$range <- lapply(b$range, function(p) { p$day <- 1L; p })
    b$marketing$flights <- list()
    b$calendar <- list(markdowns=list(), offers=list(), promotions=list(), replenishment=list())
    b
  })
  o <- world$brands[[1]]$calendar$offers[[1]]
  o$from <- 6L
  o$to <- 12L
  w$brands[[1]]$calendar$offers <- list(o)
  cut <- world$brands[[1]]$calendar$markdowns[[1]]
  cut$from <- cut$to <- 4L
  cut$weekdays <- list()
  cut$which <- "all"
  cut$rest_days <- cut$min_days <- 0L
  w$brands[[1]]$calendar$markdowns <- list(cut)
  fm_validate(world_check(w))
  w
}

run_week <- function(w, parent=NULL) {
  world_install(w)
  P$pace <<- "season"
  setup(parent=parent)
  repeat if (go()) break
  end_state()
}
w <- fixture()
stopifnot(identical(world_schema()$defaults$season_curve, w$season_curve))
invalid <- w
invalid$season_curve["launch_weeks"] <- list(NULL)
invalid$segments[[1]]$wallet_periods <- 0
invalid$macro$areas[[1]]$high_income <- 10
problems <- vapply(world_check(invalid), function(p) p$path, "")
stopifnot(all(c("season_curve.launch_weeks","segments[1].wallet_periods",
                "macro.areas[1].high_income") %in% problems))

# Solve for the same opening buy in one fortnight and two weeks. All
# products land on day one, and the second plan has no new sends or cuts.
paired <- function() {
  short <- long <- w
  long$season_days <- 14L
  for (i in seq_along(w$brands)) {
    short$brands[[i]]$stock$season_buy <- 1.2
    long$brands[[i]]$stock$season_buy <- 0.6
  }
  path <- tempfile()
  on.exit(unlink(path))
  write_checkpoint(path,run_week(short))
  short$brands[[1]]$calendar$markdowns <- list()
  split <- run_week(short,read_checkpoint(path))
  sales <- tally$sales
  whole <- run_week(long)
  stopifnot(identical(sales,tally$sales[8:14,,,drop=FALSE]),isTRUE(all.equal(split,whole,tolerance=0)))
  cat("Two weekly runs match the uninterrupted fortnight, including RNG and all boundary fields\n")
}
paired()
a <- run_week(w)
file <- tempfile()
write_checkpoint(file,a)
saved <- read_checkpoint(file)
unlink(file)
check_series(saved,w)
corrupt <- saved
corrupt$balances <- corrupt$balances[-1]
stopifnot(inherits(try(check_series(corrupt,w),silent=TRUE),"try-error"))
b <- run_week(w,saved)
print(c(day=b$elapsed, due=sum(a$sales$i[,"due"]>0L), returned=sum(tally$ret_units), used=sum(ofr$used[[1]]>0L)))
stopifnot(identical(b,run_week(w,saved)), b$elapsed==14L, any(a$markdown>0),
          identical(a$stock$bought,b$stock$bought), all(b$markdown>=a$markdown),
          all(tally$offer_cost==0), length(a$coupons)==1L, !length(b$coupons))

stopifnot(report_offers(1)$totals$sent == 0L, !length(calendar_strip(1)$lands))
check_reports <- function() {
  for (b in seq_len(N_BRANDS)) {
    out <- report_assortment(b)
    t <- out$totals
    stopifnot(t$with_shoppers==t$net_sold, t$back_in_stock+t$written_off==t$returned,
              all(vapply(out$products,function(p) p$day>0,TRUE)))
  }
  x <- ledger_view()
  for (h in head(unique(x$hh[x$day<=0 & x$returned]),10L)) {
    panel <- household_ledger(h)
    stopifnot(isTRUE(all.equal(panel$gross,sum(x$paid[x$hh==h & x$day>0L]))),
              isTRUE(all.equal(panel$refunds,sum(x$refund[x$hh==h]))),
              all(vapply(panel$lines,function(line) line$day>0L,TRUE)))
  }
}
check_reports()

# The checkpoint is captured before any morning deposits or contacts.
different <- w
different$macro$households <- 1000L
stopifnot(inherits(try(check_series(saved,different),silent=TRUE),"try-error"))
different <- w
different$brands <- rev(w$brands)
stopifnot(inherits(try(check_series(saved,different),silent=TRUE),"try-error"))
next_plan <- w
next_plan$macro$areas[[1]]$budget <- 1.25*w$macro$areas[[1]]$budget
next_plan$brands[[1]]$calendar$offers <- list()
next_plan$brands[[1]]$calendar$markdowns <- list()
next_plan$season_curve$launch_lift <- 0
next_plan$brands[[1]]$marketing$daily_base$paid_social <- 0
world_install(next_plan)
setup(parent=saved)
h <- mk$hh
due <- (7L+h$pay_phase) %% h$pay_period==0L
paid_in <- pmin(h$wallet_cap,saved$balances+h$wallet_ref*due)
k <- N_BRANDS+1L
stopifnot(identical(h$tile,saved$households$tile), identical(h$segment,saved$households$segment),
          identical(h$pay_phase,saved$households$pay_phase),
          all.equal(h$weekly_income, saved$households$weekly_income*ifelse(h$area==1L,1.25,1)),
          identical(mk$budget_left,paid_in), identical(mk$tier,saved$relationships$tier),
          identical(mk$marketing$memory[[k]],CHANNELS[[2]]$decay*saved$memory[[k]]),
          all(today$offer_cost==0), identical(ofr$members[[1]],saved$coupons[[1]]$audience$members),
          all(launched[PROD_OK]), identical(stock$bought,saved$stock$bought),
          isTRUE(all.equal(season_curve(1L),1+next_plan$season_curve$clearance_lift*clearance_share())),
          nrow(fm_calendar(next_plan,7L,saved$launched,saved$sent))==0L,
          launch_end(w$season_curve,0L)==0L)
active <- fm_calendar(next_plan,7L,saved$launched,saved$sent,saved$coupons,saved$launch_until)
stopifnot(nrow(active)==5L,all(active$kind=="offer"),all(active$day==1:5))
cat("Identity, economic override, pay phase, inherited offers, curve and dark-channel memory passed\n")

# Reconcile imported purchases and refunds even when no new sales occur.
source("tools/fm-reconcile.R")
detail <- function(w,parent) {
  dir <- tempfile()
  dir.create(dir)
  on.exit(unlink(dir,recursive=TRUE))
  args <- list(customers=TRUE,stores=TRUE,exposures=TRUE,start=fm_time())
  fm_simulate(args,list(world=w,text=world_text(w),parent=parent),dir)
  check_exports(dir)
  tx <- read.csv(file.path(dir,"transactions.csv"))
  due <- which(parent$sales$i[,"due"] %in% seq_len(w$season_days))
  old <- subset(tx,event_type=="refund" & sale_day<=0L)
  # A final-day parking failure can delay an eligible return. Every due
  # unit in this fixture must be either posted once or still scheduled.
  pending <- end_state()$sales
  retry <- intersect(parent$sales$line[due],pending$line[pending$i[,"due"]>0L])
  stopifnot(length(due)>0L, !anyDuplicated(c(old$first_line_id,retry)),
            setequal(parent$sales$line[due],c(old$first_line_id,retry)))
  if (length(retry)) {
    run_week(w,end_state())
    posted <- ledger_line(which(ledger$i[seq_len(ledger$prior),"ret_day"]>0L))
    stopifnot(all(retry %in% posted))
    cat("Final-day return retried and posted in the following week\n")
  }
}
detail(next_plan,saved)
quiet <- next_plan
for (g in seq_along(quiet$segments)) quiet$segments[[g]]$shop <- 0
detail(quiet,saved)
state <- saved
for (j in 2:14) state <- run_week(quiet,state)
stopifnot(state$elapsed==98L, all(mk$tier==1L), all(mk$budget_left<=mk$hh$wallet_cap))
check_reports()
cat("Rolling loyalty expired after 91 days without purchases\n")

pressure <- fixture("pressure")
first <- run_week(pressure)
pressure$brands[[1]]$marketing$daily_base$paid_social <- 0
world_install(pressure)
setup(parent=first)
carry <- array(first$carry,dim(MARKETING$carry)[1:3])
stopifnot(isTRUE(all.equal(MARKETING$carry[1,2,,1],CHANNELS[[2]]$decay*carry[1,2,])))
cat("Area pressure carried into a dark week\n")

# Ship a real replenishment order on the last day. A subsequent change
# to lead time must leave the already booked delivery alone.
transit_test <- function() {
  from <- fixture()
  from$brands[[1]]$stock$opening_weeks <- 0
  order <- world$brands[[1]]$calendar$replenishment[[1]]
  order$from <- order$to <- 7L
  order$weekdays <- list()
  from$brands[[1]]$calendar$replenishment <- list(order)
  fm_validate(world_check(from))
  path <- tempfile()
  on.exit(unlink(path))
  write_checkpoint(path,run_week(from))
  incoming <- read_checkpoint(path)
  transit <- incoming$stock$transit
  stopifnot(length(transit$n)>0L,all(transit$day==4L))
  to <- from
  to$brands[[1]]$calendar$replenishment <- list()
  to$brands[[1]]$stock$lead_days <- 1L
  for (i in seq_along(to$segments)) to$segments[[i]]$shop <- 0
  world_install(to)
  setup(parent=incoming)
  stopifnot(all(stock$booked[cbind(transit$day,transit$store)]))
  while(day<3L) go()
  stopifnot(identical(stock$transit,transit))
  go()
  stopifnot(!length(stock$transit$n),max(abs(stock_balance(TRUE)))<1e-8)
  cat("Stock ordered on day seven arrived on its original due date and balanced by SKU\n")
}
transit_test()
empty <- fixture()
empty$macro$households <- 0L
path <- tempfile()
write_checkpoint(path,run_week(empty))
no_one <- run_week(empty,read_checkpoint(path))
unlink(path)
stopifnot(no_one$elapsed==14L, !length(no_one$balances), !nrow(no_one$sales$i))
cat("Zero-household checkpoint round trip passed\n")

# A dependency may follow its children in the file. A branch must remain
# attached to its actual parent even when all worlds share the same seed.
chain <- function() {
  dir <- tempfile("fm series ")
  dir.create(dir)
  on.exit(unlink(dir,recursive=TRUE))
  at <- function(name) file.path(dir,name)
  fm_write(world_text(w),at("a.json"))
  fm_write(world_text(next_plan),at("b.json"))
  cli <- function(...,fail=NULL) {
    output <- suppressWarnings(system2("bin/fm",shQuote(c(...)),stdout=TRUE,stderr=TRUE))
    failed <- !is.null(attr(output,"status"))
    if (failed!=!is.null(fail) || (failed && !any(grepl(fail,output,fixed=TRUE)))) stop(paste(output,collapse="\n"))
  }
  plan <- function(x) {
    jsonlite::write_json(x,at("plan.json"),auto_unbox=TRUE)
    at("plan.json")
  }
  jobs <- list(runs=list(
    list(world=at("b.json"),resume=at("child"),out=at("grandchild")),
    list(world=at("b.json"),resume=at("base/checkpoint.fmstate"),out=at("child"),customers=TRUE),
    list(world=at("a.json"),resume=at("base"),out=at("other")),
    list(world=at("a.json"),out=at("base"),seed=423L)))
  cli("batch",plan(jobs),"--jobs","2")
  m <- fm_manifest(at("child"))
  stopifnot(m$seed==423L,m$series_offset==7L,m$elapsed_days==14L,
            identical(m$parent_state_sha256,fm_manifest(at("base"))$checkpoint_sha256))
  cli("batch",plan(jobs),"--jobs","2")
  series <- list(start="2025-01-06",runs=as.list(at(c("base","child","grandchild"))))
  cli("stitch",plan(series),"--out",at("full"))
  stopifnot(fm_manifest(at("full"))$series_mode=="continuation",
            nrow(read.csv(at("full/export.csv")))==105L)
  series$runs[[2]] <- at("other")
  cli("stitch",plan(series),"--out",at("bad"),fail="Broken checkpoint chain")
  jobs$runs[[4]]$resume <- at("grandchild")
  cli("batch",plan(jobs),"--jobs","2",fail="Cycle")
  cat("Out-of-order batch, branches, ancestry, empty calendar and cycle rejection passed\n")
}
chain()
