#  _____                 _   _                             _ _   |  Events and processes
# | ____|_   _____ _ __ | |_| |    ___   ___  _ __ ___    (_) |  |  woven together
# |  _| \ \ / / _ \ '_ \| __| |   / _ \ / _ \| '_ ` _ \   | | |  |
# | |___ \ V /  __/ | | | |_| |__| (_) | (_) | | | | | |_ | | |  |  M. Douglas Williams
# |_____| \_/ \___|_| |_|\__|_____\___/ \___/|_| |_| |_(_)/ |_|  |  and other contributors
#                                                       |__/     |
#
# A discrete-event simulation engine and language in Julia.
#
# Licensed under the MIT License. See LICENSE.md file in the project root for full license
# information.

# The state of continuous simulation: the variables that change by differential
# equations, and the processes working continuously on them.

"""
    Integration(process, derivative, condition)

A process that is working continuously: `derivative` sets the derivatives of its
variables, and it works until `condition` returns `true`, or for ever if `condition` is
`nothing`.
"""
struct Integration
    process::Process
    derivative::Function
    condition::Union{Nothing, Function}
end

"""
    ContinuousState()

The continuous part of a [`Simulation`](@ref).

# Fields

- `active::Vector{Integration}`: the processes working continuously, in the order they
  started
- `owned::IdDict{Process, Vector{Variable{Float64}}}`: the continuous variables of each
  process, in the order it created them
- `vars::Vector{Variable{Float64}}`: the variables in the state vector, in index order
- `y::Vector{Float64}`: the state vector
- `dydt::Vector{Float64}`: its derivative
- `w::RKF45`: the integrator's tolerances and work buffers
- `h::Float64`: the current step size, at first 1e-6
- `step::Union{Nothing, Float64}`: the size of fixed steps, or `nothing` for adaptive ones
- `max_step::Float64`: the longest step
- `evaluating::Bool`: true while the derivatives are being evaluated, the only time they
  can be set
"""
mutable struct ContinuousState
    const active::Vector{Integration}
    const owned::IdDict{Process, Vector{Variable{Float64}}}
    const vars::Vector{Variable{Float64}}
    const y::Vector{Float64}
    const dydt::Vector{Float64}
    const w::RKF45
    h::Float64
    step::Union{Nothing, Float64}
    max_step::Float64
    evaluating::Bool

    ContinuousState() =
        new(Integration[], IdDict{Process, Vector{Variable{Float64}}}(),
            Variable{Float64}[], Float64[], Float64[], RKF45(0), 1e-6, nothing, Inf,
            false)
end

"Return the continuous state of `sim`, which is created on first use."
function _continuous(sim::Simulation)
    isnothing(sim.continuous) && (sim.continuous = ContinuousState())
    return sim.continuous::ContinuousState
end

"Return whether `var` is a continuous variable."
iscontinuous(var::Variable) = !isnothing(getfield(var, :owner))

"Throw an `ArgumentError` unless a continuous `Variable{T}` can be made here."
function _check_continuous(T::Type, data)
    T === Float64 ||
        throw(ArgumentError("a continuous variable is a Float64, not a $T"))
    data === :accumulate ||
        throw(ArgumentError("a continuous variable's data is :accumulate, not :$data"))
    sim = current_simulation()
    (isnothing(sim) || isnothing(sim.process)) &&
        throw(ArgumentError("a continuous variable belongs to a process: create it " *
                            "within a process"))
    return nothing
end

"Make the process that is running the owner of `var`, a continuous variable."
function _own!(var::Variable{Float64})
    sim = _sim()
    process = sim.process::Process
    setfield!(var, :owner, process)
    owned = get!(() -> Variable{Float64}[], _continuous(sim).owned, process)
    push!(owned, var)
    return nothing
end

"Set the derivative of `var`, for `var.dt = value`, while it is being evaluated."
function _set_derivative!(var::Variable, value)
    sim = current_simulation()
    cs = isnothing(sim) ? nothing : sim.continuous
    index = getfield(var, :index)
    if isnothing(cs) || !(cs::ContinuousState).evaluating || index == 0
        throw(ArgumentError("dt can only be set in the body of @work_continuously"))
    end
    (cs::ContinuousState).dydt[index] = Float64(value)
    return nothing
end
