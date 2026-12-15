# Match keys across reordered rows, retaining occurrence order for duplicate keys.
fm_compare <- function(left,right) {
  read <- function(path) read.csv(path,check.names=FALSE,colClasses="character",
                                   na.strings=NULL,comment.char="",fileEncoding="UTF-8")
  x <- read(left)
  y <- read(right)
  if (anyDuplicated(names(x)) || anyDuplicated(names(y))) fm_usage("Duplicate column name")
  common <- intersect(names(x),names(y))
  keys <- intersect(c("run","day","brand_id","brand","store_id","kind","id","event_id",
                      "household_id","sequence"),common)
  make_key <- function(tab) {
    if (!length(keys)) return(as.character(seq_len(nrow(tab))))
    key <- do.call(paste,c(tab[keys],sep=" | "))
    make.unique(key,sep=" #")
  }
  kx <- make_key(x)
  ky <- make_key(y)
  both <- union(kx,ky)
  ix <- match(both,kx)
  iy <- match(both,ky)
  fields <- union(names(x),names(y))
  changes <- list()
  if (!identical(names(x),names(y))) {
    changes[[1]] <- data.frame(key="<header>",column="<schema>",
      left=paste(names(x),collapse=","),right=paste(names(y),collapse=","))
  }
  money <- c("gross_sales","store_gross_sales","online_gross_sales","returns_value","net_sales",
    "store_net_sales","online_net_sales","full_price_value","cost_of_goods","returns_written_off_at_cost",
    "staff_cost","marketing","offers","logistics","online_fulfilment","online_shipping","delivery_charges",
    "return_postage","discount","gross_spend","return_amount","net_spend")
  for (f in fields) {
    a <- if (f %in% names(x)) x[[f]][ix] else rep(NA_character_,length(ix))
    b <- if (f %in% names(y)) y[[f]][iy] else rep(NA_character_,length(iy))
    equal <- a==b
    if (!f %in% c(keys,"name","family","weekday","segment","economic_class","district","home_district","loyalty_tier",
                   "channel","offer_id","offer_name","journey_id","return_store_id")) {
      u <- suppressWarnings(as.numeric(a))
      v <- suppressWarnings(as.numeric(b))
      ok <- is.finite(u) & is.finite(v)
      digits <- if (startsWith(f,"pressure_")) 4 else if (f %in% money || startsWith(f,"spend_")) 2 else NULL
      if (!is.null(digits)) {
        u <- round(u,digits)
        v <- round(v,digits)
      }
      equal[ok] <- u[ok]==v[ok]
    }
    diff <- which(is.na(equal)|!equal)
    if (length(diff)) changes[[length(changes)+1L]] <- data.frame(
      key=both[diff],column=f,left=ifelse(is.na(a[diff]),"<missing>",a[diff]),
      right=ifelse(is.na(b[diff]),"<missing>",b[diff]))
  }
  if (length(changes)) {
    fm_table(do.call(rbind,changes))
    return(1L)
  }
  message("Equal: ",nrow(x)," rows, ",ncol(x)," columns")
  0L
}
