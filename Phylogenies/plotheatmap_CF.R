#!/usr/bin/env Rscript

# Plot psi1 concordance factors (gene, site, quartet) for several branches,
# one row per branch, stacked top to bottom in the order given on the command line.
#
# Usage:
#   Rscript concordance_psi1_stacked.R concordance_vectors.csv 12 5 30
#   -> row 1 = branch 12, row 2 = branch 5, row 3 = branch 30

library(tidyverse)
# library(boot) no longer needed

# ---------------- Settings you may want to change ----------------
col_order   <- c("gene", "site", "quartet")        # left-to-right order of the columns
col_labels  <- c(gene = "gCV", site = "sCV", quartet = "qCV")  # column headers
tile_w_in   <- 0.60   # width of one tile in inches
tile_h_in   <- 0.30   # height of one tile in inches
value_size  <- 3      # text size of the main number (ggplot units, ~3 = 8.5 pt)
text_colour <- "black"  # colour of the numbers (e.g. "grey20" darker, "grey60" lighter)
ci_size     <- 1.8    # (CI no longer drawn on the plot; CIs are still written to the CSV)
show_legend <- TRUE   # set FALSE if you add one shared legend to the final figure
n_boot      <- 1000   # bootstrap replicates
set.seed(1)           # makes the CIs reproducible between runs
# ------------------------------------------------------------------

bootstrap_ci_counts <- function(counts) {
    # Resampling N items (with replacement) from the 4 psi categories is exactly
    # a multinomial draw with the observed proportions, so we draw the bootstrap
    # counts directly instead of expanding and resampling a vector of length N.
    # Same result as boot() on the expanded data, but takes milliseconds.
    # we round the numbers because some estimates of CFs are not integers
    counts <- round(counts)
    boot_counts <- rmultinom(n_boot, size = sum(counts), prob = counts / sum(counts))
    # boot_counts: 4 rows (psi1..psi4) x n_boot columns

    tibble(
        lower_ci_count = apply(boot_counts, 1, quantile, probs = 0.025),
        upper_ci_count = apply(boot_counts, 1, quantile, probs = 0.975)
    )
}

# psi1 value + bootstrap CI for each data type, for one branch.
# All four psi counts are used in the bootstrap; only psi1 is kept at the end.
psi1_for_branch <- function(branch_id, conc_vectors) {
    # (counts are rounded to the nearest integer for the bootstrap)
    clade_data <- conc_vectors %>% filter(ID == branch_id)
    if (nrow(clade_data) == 0) stop("Branch ID ", branch_id, " not found in the input file.")

    map_dfr(c("gene", "site", "quartet"), function(type) {
        counts <- unlist(clade_data[1, paste0(type, "_psi", 1:4, "_N")])
        total  <- sum(counts)
        ci     <- bootstrap_ci_counts(counts)
        tibble(
            ID           = branch_id,
            type         = type,
            value        = clade_data[[paste0(type, "_psi1")]][1],
            lower_CI     = ci$lower_ci_count[1] / total * 100,
            upper_CI     = ci$upper_ci_count[1] / total * 100,
            total_counts = total
        )
    })
}

# ---------------- Main script ----------------
args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 2) {
    stop("Usage: Rscript concordance_psi1_stacked.R <concordance_vectors.csv> <branchID1> [branchID2 ...]")
}

csv_file   <- args[1]
branch_ids <- as.numeric(args[-1])

concordance_vectors <- read_csv(csv_file, show_col_types = FALSE)

plot_data <- map_dfr(branch_ids, psi1_for_branch, conc_vectors = concordance_vectors) %>%
    mutate(
        type       = factor(type, levels = col_order),
        # rev() so the first ID given is the top row
        row        = factor(as.character(ID), levels = rev(unique(as.character(branch_ids)))),
        main_label = scales::number(value, accuracy = 0.1),
        ci_label   = paste0("(", scales::number(lower_CI, accuracy = 0.1), ", ",
                            scales::number(upper_CI, accuracy = 0.1), ")")
    )

plot <- ggplot(plot_data, aes(x = type, y = row, fill = value)) +
    geom_tile(color = "white", linewidth = 0.5) +
    geom_text(aes(label = main_label), size = value_size, colour = text_colour) +   # value only, centred in the tile
    scale_fill_gradient(low = "white", high = "#6A9A4F", limits = c(0, 100), name = "CF (%)") +
    scale_x_discrete(position = "top", labels = col_labels, expand = c(0, 0)) +
    scale_y_discrete(expand = c(0, 0)) +
    coord_fixed(ratio = tile_h_in / tile_w_in) +   # keeps every tile the same size
    theme_minimal(base_size = 9) +
    theme(
        axis.title      = element_blank(),
        axis.text.x     = element_text(size = 9),
        axis.text.y     = element_text(size = 8),
        panel.grid      = element_blank(),
        axis.ticks      = element_blank(),
        legend.position = if (show_legend) "right" else "none",
        legend.title    = element_text(size = 7),
        legend.text     = element_text(size = 6),
        legend.key.width  = unit(0.25, "cm"),
        legend.key.height = unit(0.6, "cm"),
        plot.margin     = margin(2, 2, 2, 2)
    )

# File size grows with the number of rows, so tiles stay the same size
n_rows   <- length(unique(branch_ids))
n_cols   <- length(col_order)
width_in <- n_cols * tile_w_in + 0.45 + if (show_legend) 0.7 else 0
height_in <- max(n_rows * tile_h_in + 0.35, if (show_legend) 1.4 else 0)

id_tag <- paste(branch_ids, collapse = "_")
ggsave(paste0("concordance_psi1_", id_tag, ".pdf"), plot = plot,
       width = width_in, height = height_in)

write_csv(plot_data %>% select(ID, type, value, lower_CI, upper_CI, total_counts),
          paste0("concordance_psi1_", id_tag, ".csv"))
