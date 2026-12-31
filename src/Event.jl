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
    CallName(f, args, kwargs)

The name of an event, activity or process made by [`@event`](@ref),
[`@activity`](@ref) or [`@process`](@ref): the function name `f`, a tuple of positional argument values, and a tuple of
`name => value` pairs for the keyword arguments. The string, such as
`"arrive(Bob, 3; priority=2)"`, is built only when it is needed, for tracing
or printing, so creating them stays fast.

An argument that is long when printed is shortened. The arguments are shown as
they are when the name is read, which for a mutable argument may differ from when
the event, activity or process was created.
"""
struct CallName{A<:Tuple, K<:Tuple}
    f::String
    args::A
    kwargs::K
end

"""
    _call_name(f, args, kwargs)

Build the trace name of an event, activity or process, e.g.
`"arrive(Bob, 3; priority=2)"`, from the function name, a tuple of positional
argument values, and a tuple of `name => value` pairs for the keyword arguments.
"""
function _call_name(f::String, args::Tuple, kwargs::Tuple)
    pos = join(map(_short_string, args), ", ")
    isempty(kwargs) && return string(f, "(", pos, ")")
    kws = join(map(((k, v),) -> string(k, "=", _short_string(v)), kwargs), ", ")
    return string(f, "(", pos, "; ", kws, ")")
end

"""
    _short_string(x)

Return `x` as `string` does, but in at most 60 characters. Arrays and other
collections are cut short as they are printed, so large ones cost little.
"""
function _short_string(x)
    str = sprint(print, x; context = :limit => true)
    return length(str) > 60 ? first(str, 59) * "…" : str
end

"""
    string(name::CallName)

Build the name. An argument can hold other processes, events or activities, and
even the one being named, as when each process is given a list of them all. So
the names inside an argument show their arguments, but any inside those are
short, as in `f(…)`, and the name always comes to an end.
"""
function Base.string(name::CallName)
    depth = get(task_local_storage(), :eventloom_name_depth, 0)::Int
    depth >= 2 && return string(name.f, "(…)")
    return task_local_storage(:eventloom_name_depth, depth + 1) do
        _call_name(name.f, name.args, name.kwargs)
    end
end
Base.print(io::IO, name::CallName) = print(io, string(name))

"""
    Event

Represents a discrete event in a simulation.

# Fields
- `name::String`: the name of the event (used in tracing)
- `proc::Function`: the function to be executed

An event made by an [`@event`](@ref) function keeps its function name and
argument values, and builds its name from them only when `name` is read, for
example when it is traced or printed.
"""
struct Event <: ActiveElement
    name::Union{String, CallName}
    proc::Function
end

# `name` is always read as a String; see CallName
Base.getproperty(event::Event, field::Symbol) =
    field === :name ? string(getfield(event, :name)) : getfield(event, field)

"Prints the event name to the IO stream."
Base.show(io::IO, event::Event) =
    print(io, "Event $(event.name)")

"""
    _arg_value(arg, macroname)

Return the expression that yields an argument's value(s) inside the generated
function: the escaped name, splatted if the argument is a slurp (`xs...`).
`macroname` (e.g. `"@event"`) is used in the error for an unnamed argument.
"""
function _arg_value(arg, macroname::String)
    name, _, slurp, _ = splitarg(arg)
    isnothing(name) &&
        throw(ArgumentError("$macroname arguments must be named, given $arg"))
    return slurp ? :($(esc(name))...) : esc(name)
end

"""
    _call_values(xs, macroname)

Split the arguments `xs` of a call signature, as captured by `f_Symbol(xs__)`,
into the expressions that yield, inside the generated function, the positional
argument values and the `name => value` keyword pairs, for a [`CallName`](@ref).

Positional, typed, default, slurped (`xs...`) and keyword arguments are
supported. `macroname` (e.g. `"@event"`) is used in error messages.
"""
function _call_values(xs, macroname::String)
    # Keyword arguments arrive in a single :parameters expression
    params = filter(x -> Meta.isexpr(x, :parameters), xs)
    positional = filter(x -> !Meta.isexpr(x, :parameters), xs)
    keywords = isempty(params) ? Any[] : only(params).args
    argvals = map(arg -> _arg_value(arg, macroname), positional)
    kwvals = map(keywords) do kw
        name, _, slurp, _ = splitarg(kw)
        # A slurped kwargs collection already iterates as name => value pairs
        slurp ? :($(esc(name))...) : :($(QuoteNode(name)) => $(esc(name)))
    end
    return argvals, kwvals
end

"""
    _check_signature(sig, body, macroname)

Throw an `ArgumentError` unless `sig` is a call signature such as `f(x, y)` and
`body` is a `begin ... end` block. Return the function name and the arguments.
"""
function _check_signature(sig, body, macroname::String)
    @capture(sig, f_Symbol(xs__)) ||
        throw(ArgumentError("$macroname: the first argument must be a call " *
                            "signature such as f(x, y), given $sig"))
    # Note: MacroTools' `begin exprs__ end` pattern also matches non-blocks
    Meta.isexpr(body, :block) ||
        throw(ArgumentError("$macroname: the second argument must be a " *
                            "begin ... end block, given $body"))
    return f, xs
end

"""
    @event <sig> begin
        <body>
    end

Define a function with the specified signature that, when called, creates an
[`Event`](@ref) whose body is executed later by the simulation. The event's
name is the call with its argument values, e.g. `arrive(Bob, 3)`, and is used
in tracing.

Positional, typed, default, slurped (`xs...`) and keyword arguments are
supported. Signatures with `where` clauses or return-type annotations are not.

# Example
```julia
@event arrive(customer, n::Int; priority = 0) begin
    println("\$customer arrives")
end

e = arrive("Bob", 3)   # Event arrive(Bob, 3; priority=0)
e.proc()               # prints "Bob arrives"
```
"""
macro event(sig, body)
    f, xs = _check_signature(sig, body, "@event")
    argvals, kwvals = _call_values(xs, "@event")
    fname = string(f)   # Computed once, at macro expansion time
    quote
        $(esc(sig)) =
            Event(CallName($fname, ($(argvals...),), ($(kwvals...),)),
                  @thunk $(esc(body)))
    end
end
