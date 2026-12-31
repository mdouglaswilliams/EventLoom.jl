#  _____                 _   _                             _ _   |  Events and processes
# | ____|_   _____ _ __ | |_| |    ___   ___  _ __ ___    (_) |  |  woven together
# |  _| \ \ / / _ \ '_ \| __| |   / _ \ / _ \| '_ ` _ \   | | |  |
# | |___ \ V /  __/ | | | |_| |__| (_) | (_) | | | | | |_ | | |  |  M. Douglas Williams
# |_____| \_/ \___|_| |_|\__|_____\___/ \___/|_| |_| |_(_)/ |_|  |  and other contributors
#                                                       |__/     |
#
# A discrete-event and continuous simulation engine and language in Julia.
#
# Licensed under the MIT License. See LICENSE.md file in the project root for full license
# information.

# Plotting support for EventLoom, loaded automatically when Plots.jl is loaded
# alongside EventLoom (a package extension; see [extensions] in Project.toml).

module EventLoomPlotsExt

using EventLoom
using EventLoom: AccumulatedHistory, TalliedHistory
using Plots: plot, bar, histogram, savefig

"Throw an `ArgumentError` if a tallied history has no values to plot."
function _check_values(hist::TalliedHistory)
    isempty(hist.data) &&
        throw(ArgumentError("the history has no values to plot yet"))
    return nothing
end

"Plot an accumulated history with an optional title and save to file."
function EventLoom.plot_history(hist::AccumulatedHistory{T};
                                file::Union{AbstractString, Nothing} = nothing,
                                title::AbstractString = "History") where {T<:Real}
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

const MAX_BARS = 1000       # more bars than this are too thin to see

"Return whether integers from `low` to `high` can each have a bar."
_fit_in_bars(low::Integer, high::Integer) =
    typemin(Int) <= low && high <= typemax(Int) &&
    Int128(high) - Int128(low) < MAX_BARS       # can't overflow

"""
Plot a tallied history of integers with a bar per value, or as a continuous
histogram if they are too far apart for that, with an optional title and save to
file.
"""
function EventLoom.plot_history(hist::TalliedHistory{T};
                                file::Union{AbstractString, Nothing}=nothing,
                                title::AbstractString="Histogram") where {T<:Integer}
    _check_values(hist)
    low, high = extrema(hist.data) # minimum and maximum data values
    _fit_in_bars(low, high) ||
        return _plot_histogram(Float64.(hist.data), file, title)
    low, high = Int(low), Int(high) # small types could overflow below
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
function EventLoom.plot_history(hist::TalliedHistory{T};
                                file::Union{AbstractString, Nothing}=nothing,
                                title::AbstractString="Histogram") where {T<:Real}
    _check_values(hist)
    return _plot_histogram(hist.data, file, title)
end

"Plot `data` as a continuous histogram, and save it to `file` unless it is nothing."
function _plot_histogram(data::Vector{<:Real}, file, title)
    p = histogram(data, bins=100, title=title,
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

end # module EventLoomPlotsExt
