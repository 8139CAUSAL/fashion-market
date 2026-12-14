fm_time <- function() unname(proc.time()[["elapsed"]])

fm_simulate <- function(a, input, dir) {
  w <- input$world
  fm_write(input$text, file.path(dir,"world.json"))
  fm_table(fm_calendar(w), file.path(dir,"calendar.csv"))
  world_install(w)
  P$pace <<- "season"
  loaded <- fm_time()
  setup(record_sales=isTRUE(a$customers))
  ready <- fm_time()
  recorder <- fm_recorder(a,dir)
  repeat {
    over <- go()
    recorder$close_day(prev)
    if (over) break
  }
  recorder$finish()
  ended <- fm_time()
  stopifnot(days_complete()==w$season_days, mk$hh$n==w$macro$households)
  fm_write(export_csv(),file.path(dir,"export.csv"))
  list(load=loaded-a$start, setup=ready-loaded, run=ended-ready,
       seconds_per_day=(ended-ready)/w$season_days)
}

fm_run <- function(a) {
  input <- fm_world(a)
  w <- input$world
  flags <- list(stores=isTRUE(a$stores),customers=isTRUE(a$customers),exposures=isTRUE(a$exposures))
  mode <- w$ad_mode %||% "pressure"
  coverage <- if (!flags$exposures) "off" else if (mode=="discrete") "offers_and_paid" else "offers_only"
  if (coverage=="offers_only")
    message("Pressure mode: exposures.csv contains offer sends only. Use --ad-mode discrete for paid contacts.")
  source_info <- fm_source(a)
  identity <- list(world_sha256=fm_hash(input$text),source=source_info$sha256,commit=source_info$commit,
                   flags=flags,R=R.version.string,NetLogoR=as.character(packageVersion("NetLogoR")))
  if (file.exists(a$out) && length(list.files(a$out, all.files=TRUE,no..=TRUE))) {
    old <- tryCatch(fm_manifest(a$out),error=function(e) NULL)
    if (!identical(old$type,"run")) stop("Output is not an fm run: ",a$out)
    if (!isTRUE(a$force)) {
      if (!identical(old$identity,identity) || !fm_verify(a$out, old))
        stop("Run differs or is incomplete. Use --force to rebuild ",a$out)
      message("Verified existing run ",a$out)
      return(invisible())
    }
  }
  fm_publish(a$out, function(dir) {
    timings <- fm_simulate(a,input,dir)
    m <- list(type="run",identity=identity,source=source_info,seed=w$seed, season_days=w$season_days,
              households=w$macro$households, ad_mode=mode, exposure_coverage=coverage, flags=flags,
              brands=lapply(w$brands,function(b) b[c("id","name")]),
              upgrade_notes=as.list(input$notes), timings=timings)
    fm_finish(dir,m,fm_files(flags))
  },isTRUE(a$force))
}
