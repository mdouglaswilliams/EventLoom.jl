#  ____  _           _____             _               _ _   |  Julia Simulation Engine
# / ___|(_)_ __ ___ | ____|_ __   __ _(_)_ __   ___   (_) |  |
# \___ \| | '_ ` _ \|  _| | '_ \ / _` | | '_ \ / _ \  | | |  |  M. Douglas Williams
#  ___) | | | | | | | |___| | | | (_| | | | | |  __/_ | | |  |  and other contributors
# |____/|_|_| |_| |_|_____|_| |_|\__, |_|_| |_|\___(_)/ |_|  |
#                                |___/              |__/     |
#
# A discrete-event simulation engine and language in Julia.
#
# Licensed under the MIT License. See LICENSE.md file in the project root for full license
# information.

# Plotting support for SimEngine, loaded automatically when Plots.jl is loaded
# alongside SimEngine (a package extension; see [extensions] in Project.toml).

module SimEnginePlotsExt

using SimEngine
using SimEngine: AccumulatedHistory, TalliedHistory
using Plots: plot, bar, histogram, savefig

"Throw an `ArgumentError` if a tallied history has no values to plot."
function _check_values(hist::TalliedHistory)
    isempty(hist.data) &&
        throw(ArgumentError("the history has no values to plot yet"))
    return nothing
end

"Plot an accumulated history with an optional title and save to file."
function SimEngine.plot_history(hist::AccumulatedHistory{T};
                                file::Union{String, Nothing} = nothing,
                                title::String = "History") where {T<:Real}
    println("Displaying $title plot")
    flush(stdout)
    # Two points per value, at the start and the end of the time it lasted
    t = 0.0
    x = sizehint!(Float64[], 2 * length(hist.data))
    y = sizehint!(T[], 2 * length(hist.data))
    for (value, duration) in zip(hist.data, hist.durations)
        push!(x, t); push!(y, value)
        t += duration
        push!(x, t); push!(y, value)
    end
    p = plot(x,  y, title = title,
             xlabel = "Time", ylabel = "Value",
             legend = false)
    display(p)
    if !isnothing(file)
        println("Writing $title plot to file \"$file\"")
        savefig(p, file)
    end
    return nothing
end

"""
Plot a tallied history as a discrete histogram with an optional title and
save to file.
"""
function SimEngine.plot_history(hist::TalliedHistory{T};
                                file::Union{String, Nothing}=nothing,
                                title::String="Histogram") where {T<:Integer}
    _check_values(hist)
    low, high = extrema(hist.data) # minimum and maximum data values
    n = high-low+1 # range of data values
    histo = zeros(Int64,n) # empty histogram
    # Construct the histogram counts
    for item in hist.data
        histo[item-low+1] += 1
    end
    # Build the bar chart
    p = bar(range(low, stop=high),histo, title=title,
            xlabel="Value", ylabel="Count",
            legend=false)
    println("Displaying $title plot")
    flush(stdout)
    display(p)
    if !isnothing(file)
        println("Writing $title plot to file \"$file\"")
        savefig(p, file)
    end
    return nothing
end

"""
Plot a tallied history as a continuous histogram with an optional title and
save to file.
"""
function SimEngine.plot_history(hist::TalliedHistory{T};
                                file::Union{String, Nothing}=nothing,
                                title::String="Histogram") where {T<:Real}
    _check_values(hist)
    # Build the histogram
    p = histogram(hist.data, bins=100, title=title,
                  xlabel="Value", ylabel="Count",
                  legend=false)
    println("Displaying $title plot")
    flush(stdout)
    display(p)
    if !isnothing(file)
        println("Writing $title plot to file \"$file\"")
        savefig(p, file)
    end
    return nothing
end

end # module SimEnginePlotsExt
