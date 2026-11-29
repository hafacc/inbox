<!-- @component A send the Outbox holds, in its open thread: a row of the thread's messages, at the bottom, with when it goes, that opens it in the composer. -->
<script lang="ts">
  import type { ScheduledWord } from "@inbox/shared/outbox-drafts";
  import CalendarClock from "@lucide/svelte/icons/calendar-clock";

  let {
    word,
    when,
    snippet,
    onOpen,
  }: {
    /** where the send stands */
    word: ScheduledWord;
    /** when it goes, as the Outbox says it; null when not waiting for a time */
    when: string | null;
    /** the body's first words */
    snippet: string;
    /** open it in the composer */
    onOpen: () => void;
  } = $props();

  // Laid out as `DraftItem`, so its word lines up with the senders' names.
  const ROW =
    "w-full h-12 flex items-center gap-3 px-3 sm:px-6 border-t border-separator max-sm:h-auto max-sm:min-h-12 max-sm:px-4 max-sm:py-3";
  const SPACE = "w-[28px] max-sm:w-9 shrink-0";
  const WORD =
    "w-28 sm:w-40 max-sm:w-auto shrink-0 font-semibold truncate max-sm:text-sm";
  const tone = $derived(
    word === "Scheduled"
      ? "text-accent-strong"
      : word === "Not sent"
        ? "text-danger"
        : "text-text-secondary",
  );
</script>

<button
  type="button"
  onclick={onOpen}
  aria-label={`${word}${when === null ? "" : ` for ${when}`}${snippet ? `: ${snippet}` : ""}`}
  class={[ROW, "text-left hover:bg-surface-muted transition-colors"]}
>
  <span class={SPACE}></span>
  <span class={[WORD, tone]}>{word}</span>
  <span class="flex-1 min-w-0 truncate text-text-secondary max-sm:text-[13px]">
    {#if when !== null}
      <span class="font-semibold text-text tabular-nums">{when}</span>
      ·
    {/if}
    {snippet || "(empty)"}
  </span>
  <CalendarClock
    class="w-4 h-4 max-sm:w-[18px] max-sm:h-[18px] shrink-0 text-text-secondary"
    aria-hidden="true"
  />
</button>
