<!-- @component For older-messages.spec.ts: a thread's messages as thread-view lays them out, its older read ones folded into one row until shown. -->
<script lang="ts">
  import {
    foldOlder,
    type OpeningMessage,
    olderRuns,
  } from "@inbox/shared/thread-open";
  import { untrack } from "svelte";
  import OlderMessages from "./older-messages.svelte";

  let { messages }: { messages: OpeningMessage[] } = $props();

  // As the thread opened.
  let folded = $state.raw(untrack(() => olderRuns(messages)));
  const rows = $derived(foldOlder(messages, (message) => message.id, folded));
</script>

{#each rows as row (row.kind === "older" ? `older:${row.ids[0]}` : row.item.id)}
  {#if row.kind === "older"}
    <OlderMessages
      count={row.ids.length}
      onShow={() => {
        folded = folded.filter((run) => !run.includes(row.ids[0] ?? ""));
      }}
    />
  {:else}
    <div data-message={row.item.id}></div>
  {/if}
{/each}
