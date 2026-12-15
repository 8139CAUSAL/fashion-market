#!/usr/bin/env Rscript
# Native CLI. Model functions rely on global state, so each run gets a new process.
fm_help <- c(
  "Usage: fm [--repo ROOT] COMMAND",
  "  schema | check WORLD | events WORLD | calendar WORLD",
  "  build BASE PATCH.R -o OUT | diff A.json B.json | compare A.csv B.csv",
  "  run WORLD --out DIR [--seed N | --resume RUN_OR_FILE] [--stores] [--customers] [--force]",
  "      [--ad-mode pressure|discrete] [--exposures]",
  "  Pressure mode logs offer sends only. Use discrete for paid contacts.",
  "  batch PLAN --jobs N [--force] | stitch PLAN --out DIR"
)

fm_abort <- function(status, ...) {
  stop(structure(list(message = paste0(...), call = NULL, status = status),
                 class = c("fm_error", "error", "condition")))
}
fm_usage <- function(...) fm_abort(3L, ..., "\n", paste(fm_help, collapse = "\n"))

fm_args <- function(args, root) {
  arity <- c(schema=0, check=1, events=1, calendar=1, build=2, diff=2, compare=2, run=1, batch=1, stitch=1)
  flags <- c("force","stores","customers","exposures")
  opts <- list(build="out", run=c("out", "seed", "resume", "ad-mode", flags), batch=c("jobs","force"), stitch="out")
  out <- list()
  pos <- character()
  while (length(args)) {
    a <- args[1]
    args <- args[-1]
    if (!startsWith(a, "-")) {
      pos <- c(pos, a)
      next
    }
    key <- if (a == "-o") "out" else sub("^--", "", a)
    if (!key %in% c("repo", unlist(opts)) || !is.null(out[[key]])) fm_usage("Invalid option ", a)
    if (key %in% flags) out[[key]] <- TRUE else {
      if (!length(args) || startsWith(args[1], "--")) fm_usage("Missing value for ", a)
      out[[key]] <- args[1]
      args <- args[-1]
    }
  }
  cmd <- pos[1]
  if (!cmd %in% names(arity) || length(pos) != arity[[cmd]] + 1L) fm_usage("Invalid command or argument count")
  bad <- setdiff(names(out), c("repo", opts[[cmd]]))
  if (length(bad)) fm_usage("Unsupported option for ", cmd, ": ", bad[1])
  if (cmd %in% c("run","build","stitch") && (is.null(out$out) || !nzchar(out$out))) fm_usage("Missing output path")
  if (cmd == "batch" && is.null(out$jobs)) fm_usage("Missing --jobs")
  if (!is.null(out[["ad-mode"]]) && !out[["ad-mode"]] %in% c("pressure","discrete"))
    fm_usage("Invalid --ad-mode")
  for (key in intersect(names(out), c("jobs","seed"))) {
    val <- suppressWarnings(as.numeric(out[[key]]))
    if (!is.finite(val) || val != floor(val) || (key == "jobs" && (val < 1 || val > .Machine$integer.max)))
      fm_usage("Invalid --", key)
    out[[key]] <- val
  }
  out$repo <- normalizePath(if (is.null(out$repo)) root else out$repo, mustWork=TRUE)
  out$cmd <- cmd
  out$files <- pos[-1]
  out
}

fm_load <- function(root) {
  .libPaths(c(file.path(root, "tools", ".cache", "rlib"), .libPaths()))
  suppressPackageStartupMessages(library(NetLogoR))
  model <- file.path(root, "model")
  index <- jsonlite::fromJSON(file.path(model, "index.json"))
  for (f in index$files) sys.source(file.path(model, f), envir=globalenv())
}

fm_main <- function(args, script) {
  if (any(args %in% c("--help","-h"))) {
    cat(fm_help, sep="\n")
    return(0L)
  }
  a <- fm_args(args, dirname(dirname(script)))
  a$script <- script
  a$start <- proc.time()[["elapsed"]]
  fm_load(a$repo)
  for (path in list.files(file.path(dirname(script), "fm"), pattern="[.]R$", full.names=TRUE))
    sys.source(path, envir=environment())
  fm_dispatch(a)
}

if (sys.nframe() == 0L) {
  script <- normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(), value=TRUE)[1]))
  status <- tryCatch(fm_main(commandArgs(TRUE), script),
                     fm_error=function(e) { message(conditionMessage(e)); e$status },
                     error=function(e) { message(conditionMessage(e)); 1L })
  quit(status=status)
}
