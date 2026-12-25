defmodule Oneiroi.Seshat.Annotations do
  @moduledoc """
  The corrections beside a record (seshat#136, #141): what a read of a
  journal row, a scene, a message, a letter or an imported original
  shows beside its words, which never change. Read off the filings'
  rows, with the subject's current labels for legacy day annotations.

  The subsystem's facade (apsu#93): its siblings and the system's facade
  call it here; the work is `Annotations.Service`'s.
  """

  use Boundary,
    deps: [
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :annotations

  alias Oneiroi.Seshat.Annotations.DayDomains
  alias Oneiroi.Seshat.Annotations.Effect
  alias Oneiroi.Seshat.Annotations.Service

  @doc "Delegates to `Annotations.Service.day/5`."
  defexport(day(id, path, text, room, visible), do: Service.day(id, path, text, room, visible))

  @doc "Delegates to `Annotations.DayDomains.resolve/2`."
  defexport(day_domains_resolve(rows, id), do: DayDomains.resolve(rows, id))

  @doc "Delegates to `Annotations.Effect.check/5`."
  defexport(effect_check(e, actor, move, request, target),
    span: false,
    do: Effect.check(e, actor, move, request, target)
  )

  @doc "Delegates to `Annotations.Effect.correction/2`."
  defexport(effect_correction(s, room), span: false, do: Effect.correction(s, room))

  @doc "Delegates to `Annotations.Effect.handling/3`."
  defexport(effect_handling(reason, row, room),
    span: false,
    do: Effect.handling(reason, row, room)
  )

  @doc "Delegates to `Annotations.Effect.initial/2`."
  defexport(effect_initial(f, by), span: false, do: Effect.initial(f, by))

  @doc "Delegates to `Annotations.Effect.miss/3`."
  defexport(effect_miss(binary, s, room), span: false, do: Effect.miss(binary, s, room))

  @doc "Delegates to `Annotations.Effect.moved/2`."
  defexport(effect_moved(old, e), span: false, do: Effect.moved(old, e))

  @doc "Delegates to `Annotations.Effect.of/1`."
  defexport(effect_of(f), span: false, do: Effect.of(f))

  @doc "Delegates to `Annotations.Effect.preview/1`."
  defexport(effect_preview(e), span: false, do: Effect.preview(e))

  @doc "Delegates to `Annotations.Effect.readback/2`."
  defexport(effect_readback(f, acts), span: false, do: Effect.readback(f, acts))

  @doc "Delegates to `Annotations.Effect.room/1`."
  defexport(effect_room(arg1), span: false, do: Effect.room(arg1))

  @doc "Delegates to `Annotations.Effect.visible?/2`."
  defexport(effect_visible?(effect, room), span: false, do: Effect.visible?(effect, room))

  @doc "Delegates to `Annotations.Service.for_room/4`."
  defexport(for_room(id, subject, room, visible),
    do: Service.for_room(id, subject, room, visible)
  )

  @doc "One correction as a line beside the record: when, why, and the words it corrects."
  defexport(line(f), do: Service.line(f))

  @doc "A line for each correction of `subject`."
  defexport(lines(resident_id, subject), do: Service.lines(resident_id, subject))

  @doc "Every correction filed on `subject`, oldest first."
  defexport(of(resident_id, subject), do: Service.of(resident_id, subject))

  @doc "Delegates to `Annotations.Service.rendered/1`."
  defexport(rendered(f), do: Service.rendered(f))

  @doc "Delegates to `Annotations.Service.strip/3`."
  defexport(strip(id, path, text), do: Service.strip(id, path, text))

  @doc "Every correction filed on a subject starting `prefix`, by subject: a day's rows at once."
  defexport(under(resident_id, prefix), do: Service.under(resident_id, prefix))
end
