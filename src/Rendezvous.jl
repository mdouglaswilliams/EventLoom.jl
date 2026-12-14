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

"""
    Message <: AbstractMessage

Represents a message being sent to a process.

# Fields
- `time::Float64` - the time the message was sent
- `caller::Process` - the process sending the message
- `name::Symbol` - the type of message being sent
- `args::Array{Any, 1}` - the arguments for the message
"""
struct Message <: AbstractMessage
    time::Float64
    caller::Process
    name::Symbol
    args::Array{Any, 1}
end

"Return whether `acceptor` takes `message`: its name, and its arguments."
_takes(acceptor::Acceptor, message::Message) =
    acceptor.name === message.name && _applicable(acceptor.proc, message.args)

# applicable(proc, args...), which is several times faster without the splat for
# the sender and up to two arguments, as most messages have
function _applicable(proc::Function, args::Vector{Any})
    n = length(args)
    n == 1 && return applicable(proc, args[1])
    n == 2 && return applicable(proc, args[1], args[2])
    n == 3 && return applicable(proc, args[1], args[2], args[3])
    return applicable(proc, args...)
end

"""
    _find_message!(process::Process, acceptors, open)

Find the message that was sent first, of those in the queue of `process` that
one of the `acceptors` takes whose value in `open` is true. Return the message
and the number of the first such acceptor, or `nothing` if there is none.

A message found on the way that has the name of an open acceptor, but arguments
that none of the `acceptors` take, can't be right. It fails (see [`@send`](@ref))
and is taken out of the queue.
"""
function _find_message!(process::Process, acceptors::Vector{Acceptor}, open)
    found = nothing
    wrong = nothing                 # or a vector of messages, which is rare
    for message::Message in process.queue
        ndx, named = 0, false
        for i in eachindex(acceptors)
            open[i] && acceptors[i].name === message.name || continue
            named = true
            _takes(acceptors[i], message) && (ndx = i; break)
        end
        if ndx > 0
            found = (message, ndx)
            break
        end
        if named && !any(acceptor -> _takes(acceptor, message), acceptors)
            isnothing(wrong) && (wrong = Message[])
            push!(wrong, message)
        end
    end
    isnothing(wrong) || _refuse_wrong!(process, acceptors, wrong)
    return found
end

"Fail the messages in `wrong`, whose arguments none of the `acceptors` take."
function _refuse_wrong!(process::Process, acceptors::Vector{Acceptor},
                        wrong::Vector{Message})
    filter!(message -> !any(==(message), wrong), process.queue)
    # _reply! puts each sender first, so start with the last
    for message in reverse(wrong)
        _reply!(message,
                FailedMessage(_wrong_arguments(process, message, acceptors)))
    end
    return nothing
end

function _wrong_arguments(process::Process, message::Message, acceptors)
    accepted = [acceptor.signature for acceptor in acceptors
                if acceptor.name === message.name]
    # The first argument is the sender
    sent = _call_name(string(message.name), Tuple(message.args[2:end]), ())
    return ArgumentError("$(process.name) accepts $(join(accepted, " or ")), " *
                         "not $sent")
end

"Return the current process, for the macro called `name`, which needs one."
function _receiver(name::String)
    process = current_process()
    isnothing(process) && error("$name must be called within a process")
    return process
end

"""
    _accepts(process::Process, name::Symbol)

Return `true` if `process` is waiting in [`@accept`](@ref) for a message called
`name`, and isn't already scheduled to take one.
"""
_accepts(process::Process, name::Symbol) =
    process.state === :accepting && isnothing(process.scheduled_in) &&
    any(acceptor -> acceptor.name === name, process.acceptors)

"""
    _await_rendezvous(process::Process)

Wait in `process`, in the `:accepting` state, until a message one of its
acceptors takes is in its queue, and return that message and acceptor. A
message already queued is taken at once, without waiting.
"""
function _await_rendezvous(process::Process)
    acceptors = process.acceptors
    open = (true,)                  # @accept has only one acceptor
    while true
        found = _find_message!(process, acceptors, open)
        if !isnothing(found)
            message, ndx = found
            deleteat!(process.queue, findfirst(==(message), process.queue))
            return (message, acceptors[ndx])
        end
        process_state!(process, :accepting)
        _pause!(process)
    end
end

"""
Send `response` to the sender of `message` and let it continue now, unless it
was cancelled while it waited.
"""
function _reply!(message::Message, response)
    caller = message.caller
    sending = caller.sending
    !isnothing(sending) && sending[2] === message || return nothing
    caller.sending = nothing
    caller.response = response
    schedule_immediate(caller.notice)
    return nothing
end

"""
    FailedMessage(exception)

The response to a message that won't be answered. [`@send`](@ref) throws
`exception` in the sender.
"""
struct FailedMessage
    exception::Any
end

"""
Fail the messages in the queue of `process`, which has ended. Their senders
continue now, in the order they sent them.
"""
function _refuse_queued!(process::Process)
    queue = getfield(process, :queue)
    (isnothing(queue) || isempty(queue)) && return nothing
    # _reply! puts each sender first, so start with the last
    for message in reverse(queue)
        _reply!(message, FailedMessage(_not_accepted(process, message.name)))
    end
    empty!(queue)
    return nothing
end

_not_accepted(process::Process, name::Symbol) =
    ArgumentError("$process has terminated, so it can't accept $name")

"""
    _answer!(process::Process, message::Message, acceptor::Acceptor)

Run the body of an [`@accept`](@ref) in `process`, and send its value to the
sender of `message`. Return the value. If the body throws, the message fails.
"""
function _answer!(process::Process, message::Message, acceptor::Acceptor)
    response = try
        acceptor.proc(message.args...)
    catch
        _reply!(message, FailedMessage(ArgumentError(
            "$(process.name) didn't finish answering $(message.name)")))
        rethrow()
    end
    _reply!(message, response)
    return response
end

"""
    _accept(process::Process, name::Symbol)

Wait until `process` receives the message `name()`, then reschedule its
sender with a `nothing` response and return the sender. Used by the
[`@accept`](@ref) form without a body.
"""
function _accept(process::Process, name::Symbol)
    # A new array each time, so processes never share their acceptors
    process.acceptors = [Acceptor(name, caller -> nothing, "$name()")]
    message, _ = _await_rendezvous(process)
    _reply!(message, nothing)
    return message.caller
end

"""
    @accept <caller> <signature>

Accept a message from `caller` with the given `signature`, which has no
arguments, e.g. `@accept caller ping()`. The sender receives `nothing` as its
response.

`caller` is set, in the enclosing scope, to the process instance that sent the
message, and is also the value of the `@accept` expression.

If no such message is waiting, the process waits for one in the `:accepting`
state. Messages with other names stay queued for a later `@accept`. A waiting
process can be taken out of the wait with [`interrupt`](@ref); when it is
resumed, it waits again.
"""
macro accept(caller::Symbol, sig)
    @capture(sig, f_Symbol()) ||
        throw(ArgumentError("@accept: the second argument must be a " *
                            "signature with no arguments, such as ping(), " *
                            "given $sig"))
    return :($(esc(caller)) = _accept(_receiver("@accept"), $(QuoteNode(f))))
end

"""
    @accept <caller> <signature> begin
        <body>
    end

Accept a message from `caller` with the given `signature`, run the body, and
send its value to the sender as the response. The sender waits until the body
has finished, so the body can take simulated time, for example with
[`work`](@ref). The value of the `@accept` expression is the response. A
`return` in the body ends only the body, not the process, and gives the
response. If an error, or [`cancel`](@ref), ends the body, `@send` throws an
`ArgumentError` in the sender.

The `signature` is <name>(<arg>...) where `name` is the name associated with
the message and the `arg`s are bound to the corresponding values in the
message. `caller` is bound, in the body, to the process that sent it.

The process waits for the message as with `@accept` without a body.
"""
macro accept(caller::Symbol, sig, body)
    @capture(sig, f_Symbol(xs__)) ||
        throw(ArgumentError("@accept: the second argument must be a " *
                            "signature such as add(x, y), given $sig"))
    name = QuoteNode(f)
    args = Expr(:tuple, caller, xs...)
    proc = Expr(:->, args, body)
    quote
        let process = _receiver("@accept")
            # A new array each time, so processes never share their acceptors
            process.acceptors = [Acceptor($name, $(esc(proc)), $(string(sig)))]
            message, acceptor = _await_rendezvous(process)
            _answer!(process, message, acceptor)
        end
    end
end

"""
    _select(process::Process, acceptors::Vector{Acceptor}, open::Tuple)

Wait until a message that an open branch of [`@select`](@ref) accepts is in the
queue of `process`, and return the number of that branch. `acceptors` has what
each branch accepts, and `open` the values of the conditions.
The message goes to the front of the queue, for the `@accept` in the branch to
take.
"""
function _select(process::Process, acceptors::Vector{Acceptor}, open::Tuple)
    for value in open
        value isa Bool ||
            throw(ArgumentError("@select: a @when condition must be true or " *
                                "false, got $value"))
    end
    any(open) ||
        error("@select: no @when condition is true, so $(process.name) would " *
              "wait forever")
    process.acceptors = acceptors[collect(open)]
    while true
        found = _find_message!(process, acceptors, open)
        if !isnothing(found)
            message, ndx = found
            # To the front, so the branch's @accept takes it without looking at
            # the others, which other branches may accept
            queue = process.queue
            if first(queue) !== message
                deleteat!(queue, findfirst(==(message), queue))
                pushfirst!(queue, message)
            end
            return ndx
        end
        process_state!(process, :accepting)
        _pause!(process)
    end
end

"Return whether `ex` calls the macro `name`, also as `EventLoom.name`."
_is_macro(ex, name::Symbol) =
    Meta.isexpr(ex, :macrocall) &&
    (ex.args[1] === name || (Meta.isexpr(ex.args[1], :.) &&
                             ex.args[1].args[end] == QuoteNode(name)))

"""
    _select_branches(body)

Split the body of [`@select`](@ref) into its branches, each a tuple of the
condition, an expression for its [`Acceptor`](@ref), and the expression to run. Throw an
`ArgumentError` for anything else in the body.
"""
function _select_branches(body)
    branches = Tuple{Any, Expr, Any}[]
    exprs(ex) = Meta.isexpr(ex, :block) ?
        filter(arg -> !(arg isa LineNumberNode), ex.args) : Any[ex]
    for ex in exprs(body)
        condition, branch = true, ex
        if _is_macro(ex, Symbol("@when"))
            # The arguments are the macro's name, a line number, and the rest
            length(ex.args) == 4 ||
                throw(ArgumentError("@select: @when takes a condition and a " *
                                    "begin ... end block"))
            condition, branch = ex.args[3:4]
        end
        lines = exprs(branch)
        !isempty(lines) && _is_macro(lines[1], Symbol("@accept")) ||
            throw(ArgumentError("@select: each branch must start with " *
                                "@accept, given $ex. A branch of several " *
                                "lines needs a begin ... end block around it"))
        sig = length(lines[1].args) >= 4 ? lines[1].args[4] : nothing
        Meta.isexpr(sig, :call) && sig.args[1] isa Symbol ||
            throw(ArgumentError("@select: @accept needs a caller and a " *
                                "signature such as add(x, y), given " *
                                "$(lines[1])"))
        # A function that does nothing shows which arguments the branch takes
        proc = Expr(:->, Expr(:tuple, lines[1].args[3], sig.args[2:end]...), nothing)
        acceptor = :(Acceptor($(QuoteNode(sig.args[1])), $(esc(proc)),
                              $(string(sig))))
        push!(branches, (condition, acceptor, branch))
    end
    isempty(branches) &&
        throw(ArgumentError("@select: the body needs at least one @accept"))
    return branches
end

"""
    @select begin
        @when <condition> begin
            @accept <caller> <signature> ...
            <body>
        end
        ...
    end

Accept one message, of any of several kinds, and run the branch that accepts
it. Each branch starts with an [`@accept`](@ref), with or without a body, and
the rest of the branch runs after the message has been accepted. The value of
`@select` is the value of the branch.

A branch is open if its `condition` is true. A branch without `@when`, either
an `@accept` by itself or a `begin ... end` block that starts with one, is
always open. The process takes the message that was sent first of those an open
branch accepts, or waits for one, as with `@accept`. Messages that no open
branch accepts stay queued. Branches can accept the same name with different
arguments. If several open branches accept a message, the first one listed takes
it.

The conditions are checked once, when the process reaches `@select`, and not
again while it waits, unlike the `@when` of an [`@activity`](@ref). They must
be `true` or `false`, and normally depend on the process's own variables. It is
an error if no branch is open, as the process would wait forever.

The branches are part of the process, like those of an `if`, so they can change
its variables, and leave a loop around `@select` with `break`.

# Example
```julia
@process buffer(capacity) begin
    items = []
    while true
        @select begin
            @when length(items) < capacity begin
                @accept caller put(item) begin
                    push!(items, item)
                end
            end
            @when !isempty(items) begin
                @accept caller take() begin
                    popfirst!(items)
                end
            end
        end
    end
end
```
"""
macro select(body)
    branches = _select_branches(body)
    conditions = [esc(condition) for (condition, _, _) in branches]
    acceptors = [acceptor for (_, acceptor, _) in branches]
    # if ndx == 1 ... elseif ndx == 2 ... else the last one
    chain = esc(branches[end][3])
    for i in length(branches)-1:-1:1
        chain = Expr(:if, :(ndx == $i), esc(branches[i][3]), chain)
    end
    quote
        ndx = _select(_receiver("@select"), Acceptor[$(acceptors...)],
                      ($(conditions...),))
        $chain
    end
end

"""
    _send(sender::Process, callee::Process, name::Symbol, args::Vector{Any})

Put the message `name(args...)` in the queue of `callee`, wake `callee` if it
is waiting in [`@accept`](@ref) for it, and wait in `sender`, in the
`:delayed` state, until it is accepted. Return the response.
"""
function _send(sender::Process, callee::Process, name::Symbol, args::Vector{Any})
    callee === sender &&
        throw(ArgumentError("$sender can't send $name to itself"))
    callee.state === :terminated &&
        throw(_not_accepted(callee, name))
    message = Message(current_time(), sender, name, args)
    push!(callee.queue, message)
    sender.sending = (callee, message)
    _accepts(callee, name) && schedule_immediate(callee.notice)
    process_state!(sender, :delayed)
    _pause!(sender)
    response = sender.response
    response isa FailedMessage && throw(response.exception)
    return response
end

"""
    @send <callee> <name>(<arg>...)

Send the message `name(args...)` from the current process to the process
`callee`, and wait until `callee` accepts it with [`@accept`](@ref). Returns
the response: the value of the `@accept` body, or `nothing` for an `@accept`
without a body. Must be called within a process.

The message waits in `callee`'s queue until `callee` reaches an `@accept` for
it, so sending doesn't disturb a process that is working, holding or
suspended. Sending to a process that has terminated, or to the sending process
itself, throws an `ArgumentError`. So does a message that isn't answered
because `callee` ends first, for any reason, or because an error ends the body of
its `@accept`. The sender can catch it and carry on.

The arguments must match the signature in the `@accept`, or in one of the branches
of an [`@select`](@ref). If they don't, `@send` throws an `ArgumentError`, and
`callee` goes on waiting.
"""
macro send(callee, sig)
    if !(isa(callee, Symbol) ||
         isa(callee, Expr))
        throw(ArgumentError("@send: the first argument must be a symbol or " *
                            "expression, given $callee"))
    end
    if !(isa(sig, Expr) &&
             sig.head === :call &&
             length(sig.args) > 0 &&
             isa(sig.args[1], Symbol))
        throw(ArgumentError("@send: the second argument must be a signature " *
                            "such as add(2, 3), given $sig"))
    end
    name = QuoteNode(sig.args[1])
    quote
        let sender = current_process()
            isnothing(sender) && error("@send must be called within a process")
            _send(sender, $(esc(callee)), $name,
                  Any[sender, $(esc.(sig.args[2:end])...)])
        end
    end
end
