const PARSERS = Dict{String, Function}()

"""
    parse_metric_bindings(df::DataFrame) -> Vector{MetricBinding}

Parse a metric definition table into [`MetricBinding`](@ref) objects.

Each row in `df` describes one metric binding: which experimental metric to
construct, which simulated scenario and endpoint it applies to, whether it is
active, and how much it contributes to the total loss.

# Required columns
- `id`: Unique identifier for the binding.
- `scenario`: Scenario label used to match rows in simulated data.
- `endpoint`: Name of the simulated data column used for comparison.
- `metric.type`: Metric parser key, such as `"mean"`, `"mean_sd"`,
  `"category"`, `"quantile"`, or `"survival"`.
- `metric.<property>`: Metric-specific columns required by the selected
  `metric.type`, for example `metric.mean`, `metric.sd`, or `metric.size`.

# Optional columns
- `active`: Whether the binding is included in loss calculations. Missing or
  empty values default to `true`. Accepted values are `Bool`, `0`/`1`, and the
  strings `"false"`, `"true"`, `"0"`, and `"1"`.
- `weight`: Non-negative, finite loss multiplier. Missing or empty values
  default to `1.0`.

# Throws
Throws `ErrorException` with the row number when a row cannot be parsed. The
wrapped error may come from an unknown `metric.type`, an invalid metric
parameter, an invalid `active` value, or an invalid `weight`.

# Examples
```julia
df = DataFrame(
    id = ["m_conc_mean"],
    active = [1],
    scenario = ["Tx"],
    endpoint = ["conc_t24"],
    var"metric.type" = ["mean"],
    var"metric.size" = [40],
    var"metric.mean" = [2.1],
    var"metric.sd" = [0.2],
    weight = [2.0],
)

bindings = parse_metric_bindings(df)
```
"""
function parse_metric_bindings(df::DataFrame)
    bindings = MetricBinding[]
    for row in eachrow(df)
        mb = try
            _parse_single_binding(row)
        catch e
            msg = "Failed to process row $(rownumber(row)): $(e)"
            throw(ErrorException(msg))
        end

        push!(bindings, mb)
    end

    return bindings
end

"""
    parse_metric_bindings(data::AbstractVector) -> Vector{MetricBinding}

Parse a list of metric binding dicts (e.g. loaded from YAML) into
[`MetricBinding`](@ref) objects.

Each element must be a mapping with the same fields as a row in the tabular
format, but with `metric` as a nested mapping instead of `metric.*` columns.
Flat `metric.*` keys are also accepted and take precedence over nested ones.

# Examples
```julia
using YAML
data = YAML.load_file("metrics.yml")
bindings = parse_metric_bindings(data)
```
"""
function parse_metric_bindings(data::AbstractVector)
    bindings = MetricBinding[]
    for (i, raw_row) in enumerate(data)
        mb = try
            raw_row isa AbstractDict || throw(ArgumentError("Each entry must be a mapping, got $(typeof(raw_row))"))
            row = _flatten_yaml_row(raw_row)
            _parse_single_binding(row)
        catch e
            throw(ErrorException("Failed to process entry $i: $(e)"))
        end
        push!(bindings, mb)
    end
    return bindings
end

"""
    parse_metric_bindings(data::AbstractDict) -> Vector{MetricBinding}

Parse a mapping that wraps a list of metric bindings under one of the keys
`bindings`, `metrics`, or `data`.

# Examples
```julia
using YAML
data = YAML.load_file("metrics.yml")  # root is a mapping, not a list
bindings = parse_metric_bindings(data)
```
"""
function parse_metric_bindings(data::AbstractDict)
    for key in ("bindings", "metrics", "data")
        value = _get_nocase(data, key, nothing)
        value === nothing && continue
        value isa AbstractVector && return parse_metric_bindings(value)
        throw(ArgumentError("`$key` must be a list of metric bindings"))
    end

    # Single binding passed directly as a mapping
    _get_nocase(data, "id", nothing) !== nothing && return parse_metric_bindings([data])

    throw(ArgumentError("Cannot find metric bindings list in mapping. Expected one of keys: bindings, metrics, data"))
end

# Shared parsing logic — works with DataFrameRow or Dict{Symbol,Any}.
function _parse_single_binding(row)
    id       = string(row[:id])
    scenario = string(row[:scenario])
    endpoint = string(row[:endpoint])
    metric_type = lowercase(strip(string(_get_required(row, :type))))

    active = _parse_metric_active(row)
    haskey(PARSERS, metric_type) || throw(ArgumentError("Unknown metric type \"$metric_type\""))
    dp     = PARSERS[metric_type](row)
    weight = _parse_metric_weight(row)

    MetricBinding(id, scenario, dp, endpoint, active, weight)
end

# Flatten a YAML mapping to Dict{Symbol,Any} with plain Symbol keys.
# Supports both nested `metric:` mapping and flat `metric.type:` keys.
# Flat keys and top-level keys take precedence over nested metric keys.
function _flatten_yaml_row(raw_row::AbstractDict)
    row = Dict{Symbol, Any}()

    for (key, value) in raw_row
        key_str = lowercase(strip(string(key)))

        if key_str == "metric"
            value isa AbstractDict || throw(ArgumentError("`metric` must be a mapping, got $(typeof(value))"))
            for (mkey, mvalue) in value
                mkey_str = lowercase(strip(string(mkey)))
                row[Symbol(mkey_str)] = mvalue
            end
        elseif startswith(key_str, "metric.")
            # Flat key style: "metric.size" -> :size
            row[Symbol(key_str[8:end])] = value
        else
            # Works for plain string keys and Symbol keys
            row[Symbol(key_str)] = value
        end
    end

    return row
end

# Universal row accessors — work with DataFrameRow (CSV strings) and
# Dict{Symbol,Any} (YAML native types).

function _get_int(row, key::Symbol)
    value = _get_required(row, key)
    value isa Integer     && return Int(value)
    value isa AbstractFloat && isinteger(value) && return Int(round(value))
    value isa AbstractString && return parse(Int, strip(value))
    throw(ArgumentError("`$key` must be integer-like, got $(typeof(value))"))
end

function _get_float(row, key::Symbol)
    value = _get_required(row, key)
    value isa Real && return Float64(value)
    value isa AbstractString && return parse(Float64, strip(value))
    throw(ArgumentError("`$key` must be float-like, got $(typeof(value))"))
end

# Returns Vector{Float64}. Accepts native vector or semicolon/comma string.
function _get_float_list(row, key::Symbol)
    value = _get_required(row, key)
    if value isa AbstractVector
        return [v isa AbstractString ? parse(Float64, strip(v)) : Float64(v) for v in value]
    elseif value isa AbstractString
        s = strip(value)
        parts = occursin(';', s) ? split(s, ';') : split(s, ',')
        return parse.(Float64, strip.(parts))
    end
    throw(ArgumentError("`$key` must be a list or delimited string, got $(typeof(value))"))
end

# Returns Vector{String}. Accepts native vector or semicolon/comma string.
function _get_string_list(row, key::Symbol)
    value = _get_required(row, key)
    if value isa AbstractVector
        return String[string(v) for v in value]
    elseif value isa AbstractString
        s = strip(value)
        parts = occursin(';', s) ? split(s, ';') : split(s, ',')
        return String.(strip.(parts))
    end
    throw(ArgumentError("`$key` must be a list or delimited string, got $(typeof(value))"))
end

function _get_bool(row, key::Symbol, default::Bool)
    value = _get_optional(row, key, default)
    value === missing && return default
    value == "" && return default

    if value isa Bool
        return value
    elseif value isa Integer
        value in (0, 1) || throw(ArgumentError("`$key` must be boolean or 0/1"))
        return Bool(value)
    elseif value isa AbstractString
        str = lowercase(strip(value))
        str == "" && return default
        str in ("true", "1") && return true
        str in ("false", "0") && return false
    end

    throw(ArgumentError("`$key` must be boolean or 0/1"))
end

# For metric-specific keys, support both plain `:size` and prefixed `:metric.size`.
function _resolve_key(row, key::Symbol)
    haskey(row, key) && return key

    metric_key = Symbol("metric.$key")
    haskey(row, metric_key) && return metric_key

    throw(KeyError(key))
end

_get_required(row, key::Symbol) = row[_resolve_key(row, key)]

function _get_optional(row, key::Symbol, default)
    try
        return _get_required(row, key)
    catch e
        e isa KeyError || rethrow()
        return default
    end
end

# Case-insensitive key lookup for AbstractDict (any key type).
function _get_nocase(data::AbstractDict, key::String, default)
    key_lower = lowercase(key)
    for (k, v) in data
        lowercase(string(k)) == key_lower && return v
    end
    return default
end

function _safe_weight(x)
    if x === missing || x == ""
        return DEFAULT_METRIC_WEIGHT
    end

    x isa AbstractString ? parse(Float64, x) : Float64(x)
end

_parse_metric_weight(row) = _safe_weight(_get_optional(row, :weight, DEFAULT_METRIC_WEIGHT))

_parse_metric_active(row) = _get_bool(row, :active, DEFAULT_METRIC_ACTIVE)
