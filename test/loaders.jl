# all correct
bindings_df = DataFrame(
    id = ["1", "2", "3"],
    active = [true, false, true],
    scenario = ["scn1", "scn2", "scn3"],
    endpoint = ["A", "B", "C"],
    var"metric.type" = ["mean", "mean", "mean_sd"],
    var"metric.mean" = [1.0, 2.0, 3.0],
    var"metric.sd" = [0.1, 0.2, 0.3],
    var"metric.size" = [100, 200, 300],
    var"weight" = [2.0, missing, 0.5],
)

bindings = parse_metric_bindings(bindings_df)

@test length(bindings) == 3
@test bindings[1].metric isa MeanMetric
@test bindings[2].metric isa MeanMetric
@test bindings[3].metric isa MeanSDMetric
@test bindings[1].active == true
@test bindings[2].active == false
@test bindings[3].active == true
@test bindings[1].weight == 2.0
@test bindings[2].weight == 1.0
@test bindings[3].weight == 0.5

bindings_df_string_defaults = DataFrame(
    id = ["1", "2", "3"],
    active = [" TRUE ", " false ", ""],
    scenario = fill("scn1", 3),
    endpoint = fill("A", 3),
    var"metric.type" = fill("mean", 3),
    var"metric.mean" = fill("1.0", 3),
    var"metric.sd" = fill("0.1", 3),
    var"metric.size" = fill(100, 3),
    weight = ["2.5", "", missing],
)

bindings_string_defaults = parse_metric_bindings(bindings_df_string_defaults)

@test getproperty.(bindings_string_defaults, :active) == [true, false, true]
@test getproperty.(bindings_string_defaults, :weight) == [2.5, 1.0, 1.0]
@test all(b -> b.metric isa MeanMetric, bindings_string_defaults)
@test all(b -> b.metric.mean == 1.0 && b.metric.sd == 0.1, bindings_string_defaults)

# default active
bindings_df2 = DataFrame(
    id = ["1"],
    scenario = ["scn1"],
    endpoint = ["A"],
    var"metric.type" = ["mean"],
    var"metric.mean" = [1.0],
    var"metric.sd" = [0.1],
    var"metric.size" = [100],
)

bindings2 = parse_metric_bindings(bindings_df2)

@test length(bindings2) == 1
@test bindings2[1].active == true
@test bindings2[1].weight == 1.0

# active parsing from tabular data
bindings_df_active = DataFrame(
    id = string.(1:8),
    active = [1, 0, "1", "0", "true", "false", missing, ""],
    scenario = fill("scn1", 8),
    endpoint = fill("A", 8),
    var"metric.type" = fill("mean", 8),
    var"metric.mean" = fill(1.0, 8),
    var"metric.sd" = fill(0.1, 8),
    var"metric.size" = fill(100, 8),
)

bindings_active = parse_metric_bindings(bindings_df_active)

@test getproperty.(bindings_active, :active) == [true, false, true, false, true, false, true, true]

bindings_df_bad_active = DataFrame(
    id = ["1"],
    active = [2],
    scenario = ["scn1"],
    endpoint = ["A"],
    var"metric.type" = ["mean"],
    var"metric.mean" = [1.0],
    var"metric.sd" = [0.1],
    var"metric.size" = [100],
)

@test_throws ErrorException parse_metric_bindings(bindings_df_bad_active)

bindings_df_bad_weight = DataFrame(
    id = ["1"],
    active = [true],
    scenario = ["scn1"],
    endpoint = ["A"],
    var"metric.type" = ["mean"],
    var"metric.mean" = [1.0],
    var"metric.sd" = [0.1],
    var"metric.size" = [100],
    weight = [-1.0],
)

@test_throws ErrorException parse_metric_bindings(bindings_df_bad_weight)

# parsing error
bindings_df3 = DataFrame(
    id = ["1"],
    scenario = ["scn1"],
    endpoint = ["A"],
    var"metric.type" = ["unknown"], # error here
    var"metric.mean" = [1.0],
    var"metric.sd" = [0.1],
    var"metric.size" = [100],
)

@test_throws ErrorException parse_metric_bindings(bindings_df3)

bindings_df_row_error = DataFrame(
    id = ["1", "2"],
    active = [true, true],
    scenario = ["scn1", "scn1"],
    endpoint = ["A", "A"],
    var"metric.type" = ["mean", "mean"],
    var"metric.mean" = [1.0, 2.0],
    var"metric.sd" = [0.1, -0.2],
    var"metric.size" = [100, 100],
)

err = try
    parse_metric_bindings(bindings_df_row_error)
    nothing
catch e
    e
end

@test err isa ErrorException
@test occursin("Failed to process row 2", sprint(showerror, err))

yaml_bindings = [
    Dict(
        "id" => "m_mean_conc24_Tx",
        "scenario" => "Tx",
        "metric" => Dict(
            "type" => "mean",
            "size" => "40",
            "mean" => "2.1",
            "sd" => 0.2,
        ),
        "endpoint" => "conc_t24",
        "active" => "1",
        "weight" => "2.0",
    ),
    Dict(
        "id" => "m_biomarker_q_Tx",
        "scenario" => "Tx",
        "metric" => Dict(
            "type" => "quantile",
            "size" => 40.0,
            "levels" => ["0.25", "0.50", "0.75"],
            "values" => [0.1, 1.35, 10.1],
            "skip_nan" => "true",
        ),
        "endpoint" => "biomarker",
        "active" => true,
        "weight" => 0.5,
    ),
]

bindings_yaml = parse_metric_bindings(yaml_bindings)
@test length(bindings_yaml) == 2
@test bindings_yaml[1].metric isa MeanMetric
@test bindings_yaml[2].metric isa QuantileMetric
@test bindings_yaml[1].metric.size == 40
@test bindings_yaml[1].active == true
@test bindings_yaml[1].weight == 2.0
@test bindings_yaml[2].metric.skip_nan == true

yaml_root = Dict("bindings" => yaml_bindings)
bindings_yaml_root = parse_metric_bindings(yaml_root)
@test length(bindings_yaml_root) == 2

yaml_flat = [
    Dict(
        :id => "m_srv",
        :scenario => "Tx",
        :endpoint => "tte",
        Symbol("metric.type") => "survival",
        Symbol("metric.size") => "100",
        Symbol("metric.levels") => [0.9, 0.8, 0.7],
        Symbol("metric.values") => [10.0, 20.0, 30.0],
    ),
]
bindings_yaml_flat = parse_metric_bindings(yaml_flat)
@test length(bindings_yaml_flat) == 1
@test bindings_yaml_flat[1].metric isa SurvivalMetric

yaml_bad_size = [
    Dict(
        "id" => "m_bad",
        "scenario" => "Tx",
        "endpoint" => "conc_t24",
        "metric" => Dict(
            "type" => "mean",
            "size" => "40.5",
            "mean" => 2.1,
            "sd" => 0.2,
        ),
    ),
]

err_yaml = try
    parse_metric_bindings(yaml_bad_size)
    nothing
catch e
    e
end

@test err_yaml isa ErrorException
@test occursin("Failed to process entry 1", sprint(showerror, err_yaml))
