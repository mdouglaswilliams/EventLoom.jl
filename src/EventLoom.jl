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

"""
EventLoom is a package for discrete-event and continuous (hybrid) simulation. A model is
built from events, which happen at an instant, activities, which have a start, a duration
and a stop, and processes, which run over simulated time and are written as ordinary
sequential code. EventLoom:

- Schedules events, activities and processes on a simulated clock, in a repeatable order.
- Lets processes wait, share resources, send each other messages, and interrupt, resume
  and cancel each other.
- Collects statistics and histories of resources, activities, processes and variables as a
  simulation runs, and plots the histories when Plots.jl is loaded.
- Runs simulations within simulations, for example for Monte Carlo models.

It supports event-based, activity-based and process-based models, and mixtures of them. It
also supports continuous models: a process can work continuously, with variables that
change by differential equations between events (see [`@work_continuously`](@ref)).

EventLoom grew out of the [Racket Simulation Collection](https://planet.racket-lang.org/display.ss?package=simulation.plt&owner=williams),
a combined discrete and continuous simulation engine for Racket (formerly known as PLT
Scheme), and reimplements its discrete-event and continuous simulation. It was developed
from SimLynx, an earlier reimplementation in Julia by M. Douglas Williams and his
students at the University of Colorado Denver. Julia was chosen for its macros, which
make a compact modeling language possible; its tasks, which keep a process's local state
while it waits; and its statistics and random number libraries. The underlying architecture
is different: the Simulation Collection implements processes with Scheme continuations,
which Julia doesn't have, so EventLoom runs each process as a task.
"""
module EventLoom

using MacroTools: @capture, splitarg
using Printf: @printf
# Plotting (plot_history) lives in a package extension, ext/EventLoomPlotsExt.jl,
# loaded when Plots.jl is loaded too

# Public API. Not exported on purpose: wait and schedule (Base exports both;
# hold is the exported name for EventLoom.wait),
# mean/variance/stddev (they clash with Statistics.jl; use v.stats.mean etc.),
# the queues (they clash with DataStructures.jl),
# and internal machinery, which stays reachable as EventLoom.name.

# Modelling
export @event, @activity, @process, @schedule, @simulation, @with_resource
export Event, Activity, Process, Simulation

# Running a simulation
export start_simulation, stop_simulation, current_time, current_trace,
       current_trace!

# Process control (inside a process)
export work, hold, suspend, interrupt, resume

# Continuous simulation
export @work_continuously, integration!, monitor!

# Process control (from inside or outside a process)
export cancel

# What is still waiting, for example after a run
export waiting_processes, waiting_activities

# Messages between processes
export @send, @accept, @select

# Resources
export Resource, request, release

# Variables and statistics
export Variable, Var, ActivityStats, ProcessStats, increment!, decrement!,
       print_stats, reset_stats!, plot_history, history_data

# Information
export greet, seed

"""
    @thunk ex

Return a thunk (i.e., a function with no arguments) that executes the expression
when called. This is (currently) only used by the @event macro but may be useful
elsewhere in the future. So, we have it here at the top-level.
"""
macro thunk(ex)
    :(() -> $(esc(ex)))
end

# Abstract data type declarations

abstract type ActiveElement end
abstract type AbstractMessage end

include("Notice.jl")

# Include the active elements

include("Event.jl")
include("Activity.jl")
include("Process.jl")
include("EventList.jl")

# Numerical integration, which knows nothing about the simulation

include("Integrator.jl")

# Include the simulation framework

include("Simulation.jl")
include("Control.jl")
include("Rendezvous.jl")
include("Variable.jl")
include("Continuous.jl")
include("ActivityStats.jl")
include("ProcessStats.jl")
include("Queue.jl")
include("Resource.jl")

"""
    seed(int::Integer, ints::Integer...)

Return a seed for a random number generator made from one or more numbers,
for example a run number and a process number. Generators seeded from different
numbers give different random numbers, and the same numbers give the same ones
with the same version of Julia. Another version may give others. Each number must be
from 0 to `typemax(UInt32)`.

# Example
```julia
using Random
rng = MersenneTwister(seed(run_number, i))   # for process i in this run
work(rand(rng))
```
"""
function seed(int::Integer, ints::Integer...)::Array{UInt32, 1}
    return [UInt32(s) for s in (int, ints...)]
end

"""
    greet(io::IO = stdout)

Print the EventLoom.jl banner with the EventLoom and Julia versions.
"""
function greet(io::IO = stdout)
    printstyled(io, raw"""
         _____                 _   _                             _ _
        | ____|_   _____ _ __ | |_| |    ___   ___  _ __ ___    (_) |
        |  _| \ \ / / _ \ '_ \| __| |   / _ \ / _ \| '_ ` _ \   | | |
        | |___ \ V /  __/ | | | |_| |__| (_) | (_) | | | | | |_ | | |
        |_____| \_/ \___|_| |_|\__|_____\___/ \___/|_| |_| |_(_)/ |_|
                                                              |__/

        Events and processes woven together
        A discrete-event and continuous simulation engine and language in Julia
        """, color=:yellow)
    printstyled(io, "EventLoom.jl version $(pkgversion(@__MODULE__))\n",
                "Julia version $VERSION\n", color=:yellow)
end

end # module EventLoom
