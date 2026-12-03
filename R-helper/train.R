action_level <- function(response, topic) response > ifelse(topic == "Coast", 280, 550)

score_rows <- function(actual, predicted) {
  action_n <- sum(actual)
  correct <- sum(actual == predicted)
  detected <- sum(actual & predicted)
  data.frame(samples = length(actual), action_samples = action_n, correct = correct,
             detected = detected, accuracy_pct = 100 * correct / length(actual),
             sensitivity_pct = if (action_n) 100 * detected / action_n else NA_real_,
             pass = action_n > 0 && 5 * correct >= 4 * length(actual) && 2 * detected >= action_n)
}

score_sites <- function(sites, actual, predicted) {
  groups <- split(seq_along(sites), sites)
  scores <- lapply(groups, function(idx) score_rows(actual[idx], predicted[idx]))
  data.frame(site_code = names(groups), do.call(rbind, scores), row.names = NULL)
}

normalise_weights <- function(weights, sites) {
  shares <- weights / ave(weights, sites, FUN = sum)
  shares / min(shares)
}

adjust_weights <- function(weights, sites, actual, performance, iteration) {
  # The historical code uses rounded percentages: below 50 triggers an increase
  # towards 55; otherwise an accuracy shortfall below 80 triggers a decrease.
  metrics <- performance[match(sites, performance$site_code), ]
  sensitivity <- round(metrics$sensitivity_pct)
  accuracy <- round(metrics$accuracy_pct)
  increase <- actual & !is.na(sensitivity) & sensitivity < 50
  decrease <- actual & !is.na(sensitivity) & sensitivity >= 50 & accuracy < 80
  weights[increase] <- weights[increase] + 55 - sensitivity[increase]
  weights[decrease] <- weights[decrease] - (80 - accuracy[decrease])
  weights[weights <= 0] <- 1
  if (iteration > 10L) weights <- weights * 1.4
  weights
}

train_models <- function(prepared, backend, config, out) {
  rows <- prepared$rows
  # Shuffle the augmented training rows once before the 20% validation split.
  set.seed(config$preparation_seed)
  idx <- sample(which(rows$training_index))
  x <- prepared$features[idx, , drop = FALSE]
  site <- prepared$site[idx]
  topic <- prepared$topic[idx]
  y <- rows$response[idx]
  sites <- rows$site_code[idx]
  actual <- action_level(y, rows$Topic[idx])
  weights <- rep(10, length(y))
  fit <- function(epochs, seed) {
    backend$fit_candidate(x, site, topic, y, normalise_weights(weights, sites), epochs, seed)
  }
  history <- list()
  for (i in seq_len(config$weight_rounds)) {
    message(sprintf("Weight round %d of %d", i, config$weight_rounds))
    candidate <- fit(config$epochs, config$preparation_seed + i)
    predicted <- backend$predict_rows(candidate$model, x, site, topic)
    perf <- score_sites(sites, actual, action_level(predicted, rows$Topic[idx]))
    history[[i]] <- data.frame(stage = "weight", round = i, seed = config$preparation_seed + i,
                               validation_loss = candidate$validation_loss)
    if (i < config$weight_rounds) weights <- adjust_weights(weights, sites, actual, perf, i)
  }
  # These are the weights actually used in the last weight-selection round.
  used_for_fit <- seq_along(idx) <= floor(0.8 * length(idx))
  write.csv(data.frame(row_id = rows$row_id[idx], site_code = sites, synthetic = rows$synthetic[idx],
                       internal_set = ifelse(used_for_fit, "fit", "validation"),
                       raw_weight = weights, fit_weight = normalise_weights(weights, sites)),
            file.path(out, "training_weights.csv"), row.names = FALSE)
  model_path <- file.path(out, "model.keras")
  message(sprintf("Training the final network with seed %d.", config$network_seed))
  final <- fit(config$epochs, config$network_seed)
  final$model$save(model_path)
  history[[config$weight_rounds + 1L]] <- data.frame(stage = "final", round = 1L,
                                                      seed = config$network_seed,
                                                      validation_loss = final$validation_loss)
  write.csv(do.call(rbind, history), file.path(out, "training_history.csv"), row.names = FALSE)
  model <- backend$load_network(model_path)
  obs <- which(!rows$synthetic)
  pred <- backend$predict_rows(model, prepared$features[obs, , drop = FALSE],
                               prepared$site[obs], prepared$topic[obs])
  observed <- rows[obs, c("row_id", "site_code", "Topic", "value_raw", "response")]
  observed$split <- ifelse(rows$training_index[obs], "observed_training", "held_out_test")
  observed$predicted <- as.numeric(pred)
  observed$actual_action <- action_level(observed$response, observed$Topic)
  observed$predicted_action <- action_level(observed$predicted, observed$Topic)
  write.csv(observed, file.path(out, "predictions.csv"), row.names = FALSE)
  by_split <- split(observed, observed$split)
  overall <- lapply(by_split, function(d) {
    cbind(split = d$split[1], score_rows(d$actual_action, d$predicted_action))
  })
  by_site <- lapply(by_split, function(d) {
    cbind(split = d$split[1], score_sites(d$site_code, d$actual_action, d$predicted_action))
  })
  write.csv(do.call(rbind, overall), file.path(out, "performance.csv"), row.names = FALSE)
  write.csv(do.call(rbind, by_site), file.path(out, "performance_by_site.csv"), row.names = FALSE)
  invisible(NULL)
}
