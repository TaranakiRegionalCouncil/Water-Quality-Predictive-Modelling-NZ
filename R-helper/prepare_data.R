rain_columns <- paste0("Rain_", c("66-78", "54-66", "42-54", "30-42", "18-30", "6-18",
                                  "5-6", "4-5", "3-4", "2-3", "1-2"), "hr")

read_base <- function(path) {
  if (!file.exists(path)) stop("Missing input. Restore metadata/2_bacterial_data_with_rain.rds.", call. = FALSE)
  validate_base(readRDS(path))
}

validate_base <- function(data) {
  data <- as.data.frame(data)
  required <- c("site_code", "Topic", "value_raw", "prefix_symbol",
                "trc_parameter_name", "training_index", rain_columns)
  missing <- setdiff(required, names(data))
  if (length(missing)) stop("Input is missing columns: ", paste(missing, collapse = ", "))
  data <- data[required]
  if (anyNA(data[setdiff(required, "prefix_symbol")])) {
    stop("The base file must have complete model fields.")
  }
  if (!all(data$prefix_symbol %in% c(NA_character_, "", "<", ">"))) stop("Unexpected censoring symbol.")
  if (!all(data$Topic %in% c("Coast", "River", "Lake"))) stop("Unexpected site type.")
  if (!is.logical(data$training_index) || length(unique(data$training_index)) != 2L) {
    stop("The training flag must identify both training and test rows.")
  }
  if (any(!vapply(data[c("value_raw", rain_columns)], function(x) is.numeric(x) && all(is.finite(x)), logical(1)))) {
    stop("Bacterial concentrations and rainfall windows must be finite numbers.")
  }
  lookup <- unique(data[c("site_code", "Topic")])
  if (anyDuplicated(lookup$site_code) || !all(lookup$site_code %in% data$site_code[data$training_index])) {
    stop("Each site must have one site type and observed training samples.")
  }
  data
}

read_input_csv <- function(csv_path) {
  data <- read.csv(csv_path, check.names = FALSE, colClasses = "character",
                   na.strings = c("", "NA"), strip.white = TRUE, fileEncoding = "UTF-8-BOM")
  ids <- c("site_code", "Topic", "prefix_symbol", "trc_parameter_name", "training_index")
  numeric_fields <- c("value_raw", rain_columns)
  required <- c(ids, numeric_fields)
  if (anyDuplicated(names(data)) || !setequal(setdiff(names(data), 'sample_code'), required)) {
    stop("Use exactly the column names in metadata/council_input_template.csv.")
  }
  if (!nrow(data)) {
    stop("Include one row per observed sample.")
  }
  for (column in numeric_fields) {
    number <- suppressWarnings(as.numeric(data[[column]]))
    if (any(!is.finite(number) | number < 0)) {
      stop(column, " must contain a finite, non-negative number on every row.")
    }
    data[[column]] <- number
  }
  if (!all(data$training_index %in% c("TRUE", "FALSE"))) {
    stop("Use TRUE for training and FALSE for held-out test in training_index.")
  }
  data$training_index <- data$training_index == "TRUE"
  expected <- ifelse(data$Topic == "Coast", "Enterococci bacteria", "E.coli bacteria")
  if (anyNA(expected) || !isTRUE(all(data$trc_parameter_name == expected))) {
    stop("Use Enterococci bacteria for Coast and E.coli bacteria for River or Lake.")
  }
  # Save the site encoding order explicitly so the same RDS travels across computers.
  data$site_code <- factor(data$site_code,
                           levels = sort(unique(data$site_code), method = "radix"))
  validate_base(data)
}

clean_training <- function(data) {
  # Fit log-normal regression on order statistics separately for each organism.
  # All left-censored values share the study limit of 10. NADA returns these
  # estimates in rank order; tied limits follow their order in the base file.
  data$censored_estimate <- round(data$value_raw)
  for (idx in split(seq_len(nrow(data)), data$trc_parameter_name)) {
    below <- data$prefix_symbol[idx] %in% "<"
    if (!any(below)) next
    values <- data$value_raw[idx]
    values[below] <- 10
    fit <- NADA::ros(values, below)
    estimates <- fit$modeled[fit$censored]
    if (length(estimates) != sum(below) || any(!is.finite(estimates))) {
      stop("Censored-value fit failed for ", data$trc_parameter_name[idx[1]])
    }
    data$censored_estimate[idx[below]] <- round(estimates)
  }
  data$response <- data$censored_estimate
  data$outlier <- FALSE
  data$avg_rain <- rowMeans(data[rain_columns])
  for (idx in split(seq_len(nrow(data)), data$site_code)) {
    site <- data[idx, ]
    first <- lm(censored_estimate ~ avg_rain, data = site)
    flagged <- which(abs(rstudent(first)) > 3)
    if (!length(flagged)) next
    refit <- lm(censored_estimate ~ avg_rain, data = site[-flagged, ])
    data$response[idx[flagged]] <- predict(refit, newdata = site[flagged, ])
    data$outlier[idx[flagged]] <- TRUE
  }
  data
}

balance_sites <- function(train, seed) {
  # For the example RDS, the stored site levels preserve the synthesis order.
  by_site <- split(seq_len(nrow(train)), train$site_code)
  target <- max(lengths(by_site))
  variables <- c(rain_columns, "response")
  additions <- vector("list", length(by_site))
  for (i in seq_along(by_site)) {
    site <- train[by_site[[i]], ]
    needed <- target - nrow(site)
    if (needed == 0L) next
    # Synthesis follows the rainfall windows from oldest to newest, then the response.
    synthesis_input <- site[variables]
    names(synthesis_input) <- make.names(variables)
    generated <- synthpop::syn(synthesis_input, k = needed, method = "cart",
                               seed = seed + i, print.flag = FALSE)$syn
    names(generated) <- variables
    if (nrow(generated) != needed || any(!is.finite(as.matrix(generated)))) {
      stop("Incomplete synthetic rows at site ", site$site_code[1])
    }
    rows <- site[rep(NA_integer_, needed), , drop = FALSE]
    rows[variables] <- generated[variables]
    rows$site_code <- site$site_code[1]
    rows$Topic <- site$Topic[1]
    rows$training_index <- TRUE
    rows$synthetic <- TRUE
    rows$avg_rain <- rowMeans(rows[rain_columns])
    additions[[i]] <- rows
  }
  balanced <- do.call(rbind, c(list(train), additions))
  rownames(balanced) <- NULL
  stopifnot(all(table(balanced$site_code) == target))
  balanced
}

prepare_data <- function(base, seed) {
  train <- clean_training(base[base$training_index, ])
  train$synthetic <- FALSE
  train <- balance_sites(train, seed)
  test <- base[!base$training_index, ]
  test$censored_estimate <- NA_real_
  test$response <- test$value_raw
  test$outlier <- NA
  test$avg_rain <- rowMeans(test[rain_columns])
  test$synthetic <- FALSE
  rows <- rbind(train, test)
  rownames(rows) <- NULL
  rows$row_id <- seq_len(nrow(rows))

  lookup <- unique(train[c("site_code", "Topic")])
  lookup <- lookup[order(lookup$site_code), ]
  lookup$site_id <- seq_len(nrow(lookup)) - 1L
  lookup$topic_id <- match(lookup$Topic, sort(unique(lookup$Topic))) - 1L
  loads <- tapply(train$response, train$site_code, mean)
  lookup$load <- as.numeric(loads[as.character(lookup$site_code)])
  site <- match(rows$site_code, lookup$site_code)
  features <- cbind(load = lookup$load[site], as.matrix(rows[rain_columns]))
  scaled <- scale(features[rows$training_index, , drop = FALSE])
  center <- attr(scaled, "scaled:center")
  spread <- attr(scaled, "scaled:scale")
  if (any(!is.finite(spread) | spread <= 0)) stop("A training feature has zero or undefined variation.")
  features <- scale(features, center = center, scale = spread)
  if (any(!is.finite(features)) || any(!is.finite(rows$response))) stop("Non-finite model input.")
  list(rows = rows, features = features, site = lookup$site_id[site], topic = lookup$topic_id[site],
       preprocessing = list(sites = lookup, features = colnames(features), mean = center, sd = spread))
}
