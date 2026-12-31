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
    Acceptor

Represents the function to accept a message to a process.

# Fields
- `name::Symbol`: the name of the message to be accepted
- `proc::Function`: a function of the sender and the arguments of the message.
      `@accept` calls it to answer the message. For an `@accept` without a body,
      and in `@select`, it only shows which arguments are accepted
- `signature::String`: the signature accepted, such as `"add(x, y)"`
"""
struct Acceptor
    name::Symbol
    proc::Function
    signature::String
end

"""
    Process

Represents a process in a simulation.

# Fields
- `name::String`: the name of the process (used in tracing)
- `state::Symbol`: the process state
- `task::Task`: the task executing the process
- `notice::Notice`: the notice used to schedule the process
- `queue::Array{AbstractMessage, 1}`: the queue of messages to the process
- `acceptors::Array{Acceptor, 1}`: the list of current acceptors for the process
- `response::Any`: the response to a message send to a process
- `storage::IdDict{Symbol, Any}`: an IdDict to store the process properties
- `scheduled_in::Any`: the [`Simulation`](@ref) whose event list the process
      is on, or `nothing`. It makes checking for a process scheduled twice
      instant.
- `visit::Any`: the record of its time in the system, for the
      [`ProcessStats`](@ref) it names in `@stats`, or `nothing`
- `sending::Any`: the process and the message it is waiting for a response to,
      as a tuple, or `nothing`
- `cancelling::Bool`: true from when [`cancel`](@ref) is called until the
      process runs again, and ends
- `started::UInt64`: a number that puts processes in the order they started, or
      0 if it hasn't

A process made by a [`@process`](@ref) function builds its name only when
`name` is read, as an event does (see [`Event`](@ref)). `queue`, `acceptors`
and `storage` are created when they are first read, so a process that doesn't
use messages or the process store doesn't allocate them.

# States
- `:created`: the process has been created but is not yet running
- `:active`: the process is running
- `:working`: the process is in [`work`](@ref) or [`hold`](@ref), or working
  continuously (see [`@work_continuously`](@ref))
- `:delayed`: the process is delayed (waiting for a resource, or for a
      process to answer a message it sent with [`@send`](@ref))
- `:accepting`: the process is waiting in [`@accept`](@ref) or
      [`@select`](@ref) for a message
- `:interrupted`: the process has been interrupted by an event or another process
- `:suspended`: the process has suspended itself
- `:terminated`: the process has terminated
"""
mutable struct Process <: ActiveElement
    name::Union{String, CallName}   # read as a String; see Event
    state::Symbol
    task::Task
    notice::Notice
    # queue, acceptors and storage are nothing until first read; see below
    queue::Union{Array{AbstractMessage, 1}, Nothing}
    acceptors::Union{Array{Acceptor, 1}, Nothing}
    response::Any
    storage::Union{IdDict{Symbol, Any}, Nothing}
    scheduled_in::Any               # a Simulation (defined later) or nothing
    visit::Any                      # a Visit (defined later) or nothing
    sending::Any                    # (Process, Message) or nothing
    cancelling::Bool
    started::UInt64
    function Process(form::Union{String, CallName}, task::Task)
        x = new(form,
                :created,
                task)
        x.notice = Notice(0.0, x)
        x.queue = nothing
        x.acceptors = nothing
        x.response = nothing
        x.storage = nothing
        x.scheduled_in = nothing
        x.visit = nothing
        x.sending = nothing
        x.cancelling = false
        x.started = 0
        return x
    end
end

# `name` is always read as a String (see CallName), and `queue`, `acceptors`
# and `storage` are created on first read, so most processes never allocate them
@inline function Base.getproperty(process::Process, field::Symbol)
    if field === :name
        return string(getfield(process, :name))
    elseif field === :queue
        queue = getfield(process, :queue)
        return isnothing(queue) ? setfield!(process, :queue, AbstractMessage[]) : queue
    elseif field === :acceptors
        acceptors = getfield(process, :acceptors)
        return isnothing(acceptors) ? setfield!(process, :acceptors, Acceptor[]) :
                                      acceptors
    elseif field === :storage
        storage = getfield(process, :storage)
        return isnothing(storage) ?
            setfield!(process, :storage, IdDict{Symbol, Any}()) : storage
    else
        return getfield(process, field)
    end
end

"Return the value of the property key for the specified process."
process_store(process::Process, key::Symbol) = process.storage[key]

"Sets the value of the property key for the specified process."
function process_store!(process::Process, key::Symbol, value)
    process.storage[key] = value
end

"Prints the process name and state to the IO stream."
Base.show(io::IO, process::Process) =
    print(io, "Process $(process.name) [$(process.state)]")

"Return the process state for the specified process."
process_state(process::Process) = process.state

"Set the process state for a the specified process."
function process_state!(process::Process, state::Symbol)
    process.state = state
    if current_trace()
        @printf("%9.3f: %s\n", current_time(), process)
    end
end

"Record that the current process has started, for [`waiting_processes`](@ref)."
function _process_started!()
    sim = _sim()
    process = sim.process
    process.started = _next_seq()
    push!(sim.processes, process)
    return nothing
end

"""
    _own_process(name::String)

Return the current process, for the function or macro called `name`, which makes
it wait. Throw an error outside a process, and in another task that a process
started: the engine can only switch to and from the process's own task, so waiting
in another one would leave them both stuck.
"""
function _own_process(name::String)
    process = current_process()
    isnothing(process) && error("$name must be called within a process")
    process.task === current_task() ||
        error("$name must be called by the process itself, not by another " *
              "task, such as one started with @async")
    return process
end

"""
Record that the current process has ended. The messages it hasn't accepted fail
(see [`@send`](@ref)).
"""
function _process_ended!()
    sim = _sim()
    process = sim.process
    _leave_system!()
    delete!(sim.processes, process)
    # Forget its continuous variables and any failure not thrown in it, so a long
    # run doesn't keep them all
    if !isnothing(sim.continuous)
        cs = sim.continuous::ContinuousState
        delete!(cs.owned, process)
        delete!(cs.failures, process)
    end
    process_state!(process, :terminated)
    _refuse_queued!(process)
    return nothing
end

"""
    waiting_processes(sim = current_simulation())

Return the processes that have started and not ended, in the order they started,
without the one that is running. After a run with nothing left to do, they are
the ones that are stuck, and each one's `state` shows what it is waiting for (see
[`Process`](@ref)).

That isn't always a mistake: a process that serves others, for example, is often
left waiting for its next message, in the `:accepting` state.
"""
waiting_processes(sim = _sim()) =
    sort!(Process[process for process in sim.processes
                  if process !== sim.process];
          by = process -> process.started)

"""
    _process_stats(body)

Split the body of a [`@process`](@ref) into the expression in its `@stats` line,
or `nothing` if it has none, and the rest. Throw an `ArgumentError` if `@stats`
isn't the first line.
"""
function _process_stats(body::Expr)
    is_stats(ex) = Meta.isexpr(ex, :macrocall) && ex.args[1] === Symbol("@stats")
    lines = findall(is_stats, body.args)
    isempty(lines) && return nothing, body
    ndx = findfirst(ex -> !(ex isa LineNumberNode), body.args)
    lines == [ndx] ||
        throw(ArgumentError("@process: @stats must be the first line of the " *
                            "body, and only there"))
    # The arguments are the macro's name, a line number and the expression
    args = body.args[ndx].args
    length(args) == 3 ||
        throw(ArgumentError("@process: @stats takes one expression"))
    return args[3], Expr(:block, body.args[ndx+1:end]...)
end

"""
    @process <sig> begin
        @stats <stats>
        <body>
    end

Define a simulation process with the specified signature and implemented by the
given body. Calling the function creates a [`Process`](@ref) in the `:created`
state whose body runs later, as a task, when the simulation starts it. The
process name is the call with its argument values, e.g. `customer(Bob, 3)`, and
is used in tracing.

Each process has its own variables. But if `@process` is used inside a function,
or another block with local variables, a variable of the same name there is used
instead, and all the processes share it. Write `local x = ...` in the body to
avoid that.

An error that escapes the body stops the simulation, and
[`start_simulation`](@ref) throws it as a [`ProcessError`](@ref) that names
the process.

`@stats` can be left out. With it, the process is recorded in `stats`, a
[`ProcessStats`](@ref): how many such processes are in the system, and how long
each one stays. `stats` can use the arguments. Nothing is recorded if it is
`nothing`.

Positional, typed, default, slurped (`xs...`) and keyword arguments are
supported, as in [`@event`](@ref). Signatures with `where` clauses or
return-type annotations are not.
"""
macro process(sig, body)
    f, xs = _check_signature(sig, body, "@process")
    argvals, kwvals = _call_values(xs, "@process")
    stats, body = _process_stats(body)
    enter = isnothing(stats) ? nothing : :(_enter_system!($(esc(stats))))
    fname = string(f)   # Computed once, at macro expansion time
    quote
        $(esc(sig)) =
            Process(CallName($fname, ($(argvals...),), ($(kwvals...),)),
                    @task begin
                        try
                            _process_started!()
                            $enter
                            $(esc(body))
                        catch e
                            if e isa StopSimulation
                                _stopped!(e)
                            elseif e isa _ContinuousFailure
                                # Thrown by its derivative body or condition
                                _failed!(e.exception, e.backtrace)
                            elseif !(e isa CancelProcess)
                                # start_simulation throws it as a ProcessError
                                _failed!(e, catch_backtrace())
                            end
                        finally
                            _process_ended!()
                            yieldto(_sim().control_task)
                        end
                    end)
    end
end
