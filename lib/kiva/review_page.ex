defmodule Kiva.ReviewPage do
  @moduledoc "Bounded, oldest-first work lists. Expose the oldest wait even on a later page."
  import Ecto.Query
  alias Kiva.Repo

  @size 6

  def fetch(query, requested, slice \\ nil) do
    total = Repo.aggregate(query, :count)
    pages = max(1, div(total + @size - 1, @size))
    page = requested |> max(1) |> min(pages)
    offset = (page - 1) * @size
    count = min(total - offset, @size)

    slice =
      slice ||
        fn direction, skip, take ->
          query
          |> order_by([r], [{^direction, r.updated_at}, {^direction, r.id}])
          |> offset(^skip)
          |> limit(^take)
          |> Repo.all()
        end

    # Scan from the nearer end. The last page may contain fewer than @size rows.
    entries =
      if offset > div(total, 2) do
        slice.(:desc, total - offset - count, count) |> Enum.reverse()
      else
        slice.(:asc, offset, count)
      end

    first = if page == 1, do: List.first(entries), else: List.first(slice.(:asc, 0, 1))
    %{total: total, page: page, pages: pages, oldest: first && first.updated_at, entries: entries}
  end
end
