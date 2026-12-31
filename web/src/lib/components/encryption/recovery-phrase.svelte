<!-- @component A new recovery phrase, shown once: the eight words numbered with Copy and Download, then a separate step, with the words hidden, where two of them are typed back before it is saved. -->
<script lang="ts">
  import Check from "@lucide/svelte/icons/check";
  import Copy from "@lucide/svelte/icons/copy";
  import Download from "@lucide/svelte/icons/download";
  import KeyRound from "@lucide/svelte/icons/key-round";
  import { tick, untrack } from "svelte";
  import { touchOnly } from "../../keyboard";
  import { confirmPositions, wordMatches } from "../../pgp/pgp-doc";
  import FieldError from "../field-error.svelte";

  let {
    phrase,
    finishLabel = "Finish",
    onFinish,
  }: {
    phrase: string;
    finishLabel?: string;
    // Saves the phrase's seal; rejects when that fails.
    onFinish: () => Promise<void>;
  } = $props();

  const id = $props.id();
  const words = $derived(phrase.split(" "));
  const positions = untrack(() => confirmPositions(phrase.split(" ").length));
  let typed = $state(["", ""]);
  let checking = $state(false);
  let copied = $state(false);
  let busy = $state(false);
  // why a typed word is wrong, by field
  let wordErrors = $state<(string | null)[]>([null, null]);
  let copyError = $state<string | null>(null);
  let saveError = $state<string | null>(null);
  let continueButton = $state<HTMLButtonElement | null>(null);

  async function showCheck() {
    checking = true;
    await tick();
    // on a phone the heading takes focus, so the keyboard doesn't open by itself
    const target = touchOnly() ? `${id}-title` : `${id}-word-0`;
    document.getElementById(target)?.focus();
  }

  async function showWords() {
    checking = false;
    wordErrors = [null, null];
    saveError = null;
    await tick();
    continueButton?.focus();
  }

  async function copy() {
    try {
      await navigator.clipboard.writeText(phrase);
      copyError = null;
      copied = true;
      setTimeout(() => {
        copied = false;
      }, 2_000);
    } catch {
      copyError = "Couldn't copy. Write the words down instead.";
    }
  }

  function download() {
    const text = `Recovery phrase for encrypted mail at inbox.hafa.cc\n\n${words
      .map((word, index) => `${index + 1}. ${word}`)
      .join("\n")}\n`;
    const url = URL.createObjectURL(new Blob([text], { type: "text/plain" }));
    const link = document.createElement("a");
    link.href = url;
    link.download = "inbox-recovery-phrase.txt";
    link.click();
    setTimeout(() => URL.revokeObjectURL(url), 10_000);
  }

  // Escape in the check goes back to the words, as Back does.
  function escapeBack(event: KeyboardEvent) {
    if (event.key === "Escape" && !busy) {
      event.preventDefault();
      event.stopPropagation();
      void showWords();
    }
  }

  async function finish() {
    if (busy) return;
    wordErrors = positions.map((position, index) =>
      wordMatches(typed[index] ?? "", words[position] ?? "")
        ? null
        : `That's not word ${position + 1}.`,
    );
    const wrong = wordErrors.findIndex((message) => message !== null);
    if (wrong !== -1) {
      document.getElementById(`${id}-word-${wrong}`)?.focus();
      return;
    }
    busy = true;
    saveError = null;
    try {
      await onFinish();
    } catch (failure) {
      console.error("saving the recovery phrase failed", failure);
      saveError = "Couldn't save it. Check your connection and try again.";
    } finally {
      busy = false;
    }
  }

  const button =
    "h-9 flex items-center gap-2 px-3.5 rounded-full border border-border bg-surface text-sm font-medium hover:bg-surface-hover";
</script>

<section
  aria-labelledby={`${id}-title`}
  class="rounded-xl border border-border bg-surface p-5 shadow-pop"
>
  {#if !checking}
    <div class="flex items-center gap-2.5">
      <KeyRound class="w-[18px] h-[18px] text-accent" aria-hidden="true" />
      <h2 id={`${id}-title`} class="text-base font-semibold">
        Your recovery phrase
      </h2>
    </div>
    <p class="mt-1.5 text-[13px] text-text-secondary">
      If you lose every passkey, these 8 words unlock your mail. This is the
      only time they're shown.
    </p>
    <ol
      class="mt-4 grid grid-cols-2 grid-rows-4 grid-flow-col gap-2 list-none p-0"
    >
      {#each words as word, index (index)}
        <li
          class="h-10 flex items-center gap-2.5 px-3 rounded-xl bg-surface-muted"
        >
          <span class="w-4 text-[13px] text-text-secondary tabular-nums"
            >{index + 1}</span
          >
          <span class="text-[15px] font-medium">{word}</span>
        </li>
      {/each}
    </ol>
    <div class="mt-3 flex gap-2">
      <span class="relative">
        <button
          type="button"
          class={button}
          aria-describedby={copyError ? `${id}-copy-error` : undefined}
          onclick={copy}
        >
          {#if copied}
            <Check class="w-4 h-4 text-done" aria-hidden="true" />
            Copied
          {:else}
            <Copy class="w-4 h-4 text-text-secondary" aria-hidden="true" />
            Copy
          {/if}
        </button>
        <FieldError id={`${id}-copy-error`} message={copyError} />
      </span>
      <button type="button" class={button} onclick={download}>
        <Download class="w-4 h-4 text-text-secondary" aria-hidden="true" />
        Download
      </button>
    </div>
    <div class="mt-4 flex justify-end">
      <button
        type="button"
        bind:this={continueButton}
        onclick={showCheck}
        class="h-11 px-7 rounded-full bg-accent text-on-accent text-[15px] font-semibold"
      >
        Continue
      </button>
    </div>
  {:else}
    <form
      onsubmit={(event) => {
        event.preventDefault();
        void finish();
      }}
    >
      <div class="flex items-center gap-2.5">
        <KeyRound class="w-[18px] h-[18px] text-accent" aria-hidden="true" />
        <h2
          id={`${id}-title`}
          tabindex="-1"
          class="text-base font-semibold outline-none"
        >
          Check your recovery phrase
        </h2>
      </div>
      <p class="mt-1.5 text-[13px] text-text-secondary">
        Type these two words from the phrase you saved.
      </p>
      <div class="mt-4 grid grid-cols-2 gap-3">
        {#each positions as position, index (position)}
          <label class="flex flex-col gap-1 text-[13px] text-text-secondary">
            Word {position + 1}
            <span class="relative">
              <input
                id={`${id}-word-${index}`}
                type="text"
                autocomplete="off"
                autocapitalize="off"
                spellcheck="false"
                bind:value={typed[index]}
                oninput={() => (wordErrors[index] = null)}
                onkeydown={escapeBack}
                aria-invalid={wordErrors[index] ? "true" : undefined}
                aria-describedby={wordErrors[index]
                  ? `${id}-word-error-${index}`
                  : undefined}
                class="w-full h-10 px-3 rounded-xl border border-border bg-surface text-[15px] text-text outline-none focus:border-focus aria-invalid:border-danger"
              >
              <FieldError
                id={`${id}-word-error-${index}`}
                message={wordErrors[index] ?? null}
              />
            </span>
          </label>
        {/each}
      </div>
      <div class="mt-10 flex items-center justify-between gap-2">
        <button
          type="button"
          disabled={busy}
          onclick={showWords}
          onkeydown={escapeBack}
          class="h-11 px-4 rounded-full text-[15px] font-medium hover:bg-surface-hover disabled:text-text-secondary"
        >
          Back
        </button>
        <button
          type="submit"
          onkeydown={escapeBack}
          disabled={busy || typed.some((word) => word.trim() === "")}
          class="h-11 px-7 rounded-full bg-accent text-on-accent text-[15px] font-semibold disabled:bg-surface-muted disabled:text-text-secondary"
        >
          {busy ? "Saving…" : finishLabel}
        </button>
      </div>
      <!-- room kept for the line so a failed save moves nothing -->
      <p role="alert" class="mt-2 min-h-5 text-right text-[13px] text-danger">
        {saveError ?? ""}
      </p>
    </form>
  {/if}
</section>
