# Water-Quality-Predictive-Modelling-NZ
Reproducible training code and anonymised example data for “Predicting faecal indicator bacteria concentrations at popular swimming sites in Taranaki using deep learning and continuous rainfall monitoring,” submitted to the Journal of Hydrology (New Zealand).

# Rainfall and recreational-water bacteria

Train a neural network to estimate **E. coli** at river and lake sites and **enterococci** at coastal sites. The repository includes the rainfall-linked example data and a single script that prepares the data, learns sample weights, trains the network and evaluates the saved model.

**New to R?** The [PDF setup guide](Setup-and-training.pdf) walks through the first run and explains the results.

**Using your own data?** Open the [example CSV](metadata/2_bacterial_data_with_rain.csv) to see the data layout, or start with the [blank template](metadata/council_input_template.csv). After sourcing the trainer, use `run_training("quick", input_file = "my_samples.csv")`, then `run_training("full", input_file = "my_samples.csv")`. The trainer validates the CSV directly. For the verified example fit, use `run_training()` with the supplied RDS, which stores the original site encoding order. CSV inputs use site codes sorted as text and can yield different model scores.


## Start in RStudio

1. Install [64-bit R](https://cran.r-project.org/) and [RStudio Desktop](https://posit.co/download/rstudio-desktop/). If you downloaded a ZIP from GitHub, extract it first.
2. Double-click **bacterial-training.Rproj** in the extracted folder. Run these lines one at a time in the **Console** pane.

   ```r
   source("run_training.R")
   run_training("setup")
   run_training("quick")
   ```

3. When the short test prints **Finished**, start the full training run.

   ```r
   run_training()
   ```

Setup needs internet access to install R packages and a compatible Python environment. An ordinary CPU is sufficient. After setup, training uses the bundled example data and the local package cache. In a new RStudio session, run the `source` line again before calling `run_training()`.

### From a terminal

Run these commands inside the extracted project folder. You may also give Rscript the quoted full path to the script from another directory.

```sh
Rscript --vanilla run_training.R setup
Rscript --vanilla run_training.R quick
Rscript --vanilla run_training.R
```

| Mode | What it does |
| --- | --- |
| `setup` | Checks the input, installs missing dependencies and tests TensorFlow. Run once per R installation or after clearing its caches. |
| `check` | Checks the input and loads the installed backend. |
| `quick` | Uses all the data, two weight rounds and one final fit, at one epoch per fit. Use this to check the installation. |
| `full` (default) | Uses 40 weight rounds and one final fit, at 20 epochs per fit. An epoch is one pass over the fitting rows. The console reports each round. |

## Data and results

The default training input is `metadata/2_bacterial_data_with_rain.rds`. The supplied file contains anonymised example data from Taranaki, New Zealand, drawn from 11,428 observed samples at 40 recreational-water sites. It includes site types and 11 rainfall windows. The supplied split assigns 10,260 rows to training and 1,168 to the test set. Site labels are replacements. Dates, coordinates, station names and source identifiers have been omitted. Measurements are derived from observed data and may be linkable to the source by someone with access to it.

Use the RDS as supplied. Its row order and stored site-factor levels preserve the order used for censoring estimates, synthetic draws, site embeddings and the fitting/validation split. Re-sorting rows or rebuilding the site factor can change the fit even with the same seeds. The export preserves this ordering information for reproducibility.

Each completed run has its own folder under `output/`. Open **performance.csv** first and read the `held_out_test` row. Accuracy is the percentage of all samples classified correctly. Action sensitivity is the percentage of observed Action samples detected. The Action thresholds in this study are greater than 280 per 100 mL at coastal sites and greater than 550 per 100 mL at freshwater sites.

| File in a run folder | Contents |
| --- | --- |
| `model.keras`, `preprocessing.rds` | The selected network and its matching feature order, site/type indices, site loads, training means and standard deviations. Keep them together. |
| `predictions.csv` | One row per observed sample, with its generated row ID, split, original value, evaluation response, prediction and Action flags. |
| `performance.csv`, `performance_by_site.csv` | Overall and site-level counts, accuracy and sensitivity for each split. A pass requires at least 80% accuracy and 50% sensitivity using exact counts. A site with zero observed Action samples has undefined sensitivity and cannot pass. |
| `training_history.csv`, `training_weights.csv` | Seed and validation loss for each fit, plus the weights and internal fit/validation assignment keyed to the processed row ID. |
| `processed_rows.rds`, `synthesis.log`, `run_info.txt` | Observed and synthetic rows with preprocessing fields, messages from synthesis, settings, input checksum, elapsed time and software versions. |

## How training works

1. Training observations reported below detection are assigned the study limit of 10 and estimated separately by organism using regression on order statistics. Above-range results retain the reported numeric bound. Training concentrations are rounded. Per-site rainfall regressions replace responses with absolute studentised residuals above 3.
2. CART synthesis adds training rows up to the largest site's count. With the supplied input, this gives 530 rows per site, including 10,940 synthetic rows overall. Site loads and the mean and standard deviation of each continuous predictor are calculated on the augmented training set.
3. The network combines site and site-type embeddings with the site load and 11 rainfall windows. The dense layers have 80, 60 and 20 units. Training uses weighted mean absolute error, Adam, batches of 32 and an initial learning rate of 0.02 that halves every five epochs. A fixed shuffle assigns the last 20% of augmented training rows to internal validation.
4. The default run starts with equal weights. The original training code uses **rounded sensitivity below 50%** to trigger an increase towards 55%. At higher sensitivities, accuracy below 80% triggers a decrease. Only Action rows receive these additive changes. Non-positive weights are reset to one, weights are normalised within site, and the later rounds dampen the relative size of updates. Final fits use the weights applied in round 40.
5. The full run uses preparation seed **1000** for synthetic data and row shuffling, seeds **1001 through 1040** for the weight rounds and network seed **31014** for the single final fit. The script reloads the saved network to score observed records. Evaluation uses cleaned concentrations for observed training rows and original numeric values for the test period.

The seeds are set in `run_training.R`. Training requests deterministic TensorFlow operations on CPU with one intra-operation and one inter-operation thread. For comparisons between runs, match the input file, software versions and hardware and check the seeds and versions recorded in `run_info.txt`. Historical test scores informed the choice of seeds. An independent performance estimate would require a new evaluation period.

## Software

The package was exercised on 64-bit Windows with R 4.6.0. Setup uses CRAN for **NADA** (censoring), **synthpop** (synthetic training rows) and **reticulate** (the R/Python connection). Reticulate manages **Python 3.11**, **TensorFlow 2.14.0**, **Keras 2.14.0** and **NumPy 1.26.4**. The version requirements are in `R-helper/environment.R`. The neural network is in `R-helper/network.py`. [NADA](https://cran.r-project.org/package=NADA) · [synthpop](https://www.synthpop.org.uk/) · [reticulate environments](https://pkgs.rstudio.com/reticulate/reference/py_require.html) · [TensorFlow release](https://pypi.org/project/tensorflow/2.14.0/)

To publish this folder with Git, use it as the repository root. Git excludes generated runs under `output/`. For a manual browser upload, extract the source-only ZIP and upload its contents. Keep any private copy containing your local data separate from that export.
