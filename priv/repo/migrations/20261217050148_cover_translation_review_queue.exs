defmodule Kiva.Repo.Migrations.CoverTranslationReviewQueue do
  use Ecto.Migration

  # An age-only index still fetches the heap for every draft and source
  # exclusion. Cover both filters so even an exact count can use the index.
  def change do
    drop index(:loans_lc, [:updated_at, :id],
           name: :loan_translation_queue,
           where: "translation_status IN ('machine', 'needs_review', 'rejected')"
         )

    create index(:loans_lc, [:updated_at, :id],
             name: :loan_translation_queue_by_target,
             include: [:loan_id],
             where:
               "translation_status IN ('machine', 'needs_review', 'rejected') AND NOT is_source"
           )
  end
end
