fm_time <- function() unname(proc.time()[["elapsed"]])

fm_simulate <- function(a, input, dir) {
  w <- input$world
  fm_write(input$text, file.path(dir,"world.json"))
  parent <- input$parent
  fm_table(fm_calendar(w,series_origin(parent),parent$launched,parent$sent,parent$coupons,parent$launch_until),
           file.path(dir,"calendar.csv"))
  world_install(w)
  P$pace <<- "season"
  loaded <- fm_time()
  setup(parent=parent)
  ready <- fm_time()
  recorder <- fm_recorder(a,dir)
  repeat {
    over <- go()
    recorder$close_day(prev)
    if (over) break
  }
  recorder$finish()
  write_checkpoint(file.path(dir,"checkpoint.fmstate"))
  ended <- fm_time()
  stopifnot(days_complete()==w$season_days, mk$hh$n==w$macro$households)
  fm_write(export_csv(),file.path(dir,"export.csv"))
  list(load=loaded-a$start, setup=ready-loaded, run=ended-ready,
       seconds_per_day=(ended-ready)/w$season_days)
}

fm_parent <- function(path,out) {
  if (is.null(path)) return(NULL)
  if (dir.exists(path)) path <- file.path(path,"checkpoint.fmstate")
  if (!file.exists(path)) stop("Missing parent checkpoint ",path)
  dir <- dirname(normalizePath(path))
  if (dir.exists(out) && normalizePath(out)==dir) stop("Keep parent and child in separate run directories")
  hash <- fm_sha(path)
  if (basename(path)=="checkpoint.fmstate" && file.exists(file.path(dir,"manifest.json"))) {
    m <- fm_manifest(dir)
    if (!identical(hash,m$checkpoint_sha256) || !fm_verify(dir,m)) stop("Parent run failed verification: ",dir)
  }
  list(state=read_checkpoint(path),hash=hash)
}

fm_run <- function(a) {
  imported <- fm_parent(a$resume,a$out)
  if (!is.null(imported)) {
    if (!is.null(a$seed) && a$seed!=imported$state$seed) fm_usage("A continuation inherits its seed")
    a$seed <- imported$state$seed
    a$parent_mode <- imported$state$mode
  }
  input <- fm_world(a)
  input$parent <- imported$state
  check_series(input$parent,input$world)
  offset <- series_origin(input$parent)
  w <- input$world
  flags <- list(stores=isTRUE(a$stores),customers=isTRUE(a$customers),exposures=isTRUE(a$exposures))
  mode <- w$ad_mode %||% "pressure"
  coverage <- if (!flags$exposures) "off" else if (mode=="discrete") "offers_and_paid" else "offers_only"
  if (coverage=="offers_only")
    message("Pressure mode: exposures.csv contains offer sends only. Use --ad-mode discrete for paid contacts.")
  source_info <- fm_source(a)
  identity <- list(world_sha256=fm_hash(input$text),source=source_info$sha256,commit=source_info$commit,
                   series_offset=offset,parent_state_sha256=imported$hash,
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
              checkpoint_sha256=fm_sha(file.path(dir,"checkpoint.fmstate")),parent_state_sha256=imported$hash,
              series_offset=offset,elapsed_days=offset+w$season_days,
              households=w$macro$households, ad_mode=mode, exposure_coverage=coverage, flags=flags,
              brands=lapply(w$brands,function(b) b[c("id","name")]),
              upgrade_notes=as.list(input$notes), timings=timings)
    fm_finish(dir,m,fm_files(flags))
  },isTRUE(a$force))
}
