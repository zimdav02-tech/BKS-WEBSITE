<!-- LOVABLE:BEGIN -->
> [!IMPORTANT]
> This project is connected to [Lovable](https://lovable.dev). Avoid rewriting
> published git history — force pushing, or rebasing/amending/squashing commits
> that are already pushed — as it rewrites history on Lovable's side and the
> user will likely lose their project history.
>
> Commits you push to the connected branch sync back to Lovable and show up in
> the editor, so keep the branch in a working state.
<!-- LOVABLE:END -->

- Apply Cloud schema changes through the migration tool; Drizzle owns `drizzle/migrations` and database types. Keep the supplied `supabase/migrations` sources intact so requested SQL remains traceable, and create or configure storage buckets through the storage tools rather than SQL.
