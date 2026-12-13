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

# This is a placeholder for the future definition of an activity.

"""
    Activity

Represents an activity in a simulation.

# Fields
- `name::String`: the name of the activity (used in tracing)
- `enter::Union{Event, Nothing}`: the enter event for the activity
- `duration::Function`: the function to compute the activity duration
- `exit::Union{Event, Nothing}`: the exit event for the activity
"""
struct Activity <: ActiveElement
    name::String
    enter::Union{Event, Nothing}
    duration::Function
    exit::Union{Event, Nothing}
end

"Prints the activity name to the IO stream."
Base.show(io::IO, activity::Activity) =
    print(io, "Activity $(activity.name)")

"""
    @activity <sig> begin
        <body>
    end

Define a simulation activity with the specified signature and implemented by the
given body. The exact format is TBD.
"""
macro activity(sig, body)
end

