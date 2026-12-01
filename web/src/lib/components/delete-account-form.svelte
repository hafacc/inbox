<!-- @component The account deletion's confirmation: type "delete", then the Delete account button; for Settings › General and the /delete page. -->
<script lang="ts">
  let {
    onDelete,
  }: {
    /** delete the account; throws when the server couldn't */
    onDelete: () => Promise<void>;
  } = $props();

  const DELETE_WORD = "delete";
  let typed = $state("");
  let deleting = $state(false);
  let error = $state<string | null>(null);
  const confirmed = $derived(typed.trim().toLowerCase() === DELETE_WORD);

  async function deleteAccount() {
    if (!confirmed || deleting) return;
    deleting = true;
    error = null;
    try {
      await onDelete();
    } catch (failure) {
      console.error("account deletion failed", failure);
      error =
        "Couldn't delete the account. Check your connection and try again.";
      deleting = false;
    }
  }
</script>

<form
  class="mt-3 flex flex-wrap items-center gap-2"
  onsubmit={(event) => {
    event.preventDefault();
    void deleteAccount();
  }}
>
  <label class="flex items-center gap-2 text-[13px]">
    Type <strong class="font-semibold">{DELETE_WORD}</strong> to confirm
    <input
      type="text"
      autocomplete="off"
      spellcheck="false"
      bind:value={typed}
      disabled={deleting}
      class="h-9 w-40 px-3.5 rounded-full border border-border bg-transparent text-sm"
    >
  </label>
  <button
    type="submit"
    disabled={!confirmed || deleting}
    class="h-9 px-4 rounded-full bg-danger text-on-danger text-sm font-semibold disabled:opacity-40"
  >
    {deleting ? "Deleting…" : "Delete account"}
  </button>
</form>
{#if error}
  <p role="alert" class="mt-2 text-[13px] text-danger">{error}</p>
{/if}
