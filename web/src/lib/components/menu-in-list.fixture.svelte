<!-- @component For menu-in-list.spec.ts: a list's day cards and open thread, as thread-list draws them, with a menu open in the open thread (MenuSheet, as the snooze menu is). -->
<script lang="ts">
  import MenuSheet from "./menu-sheet.svelte";

  // The open thread lifts out of its day's card, splitting it in two.
  let chunks = $state(["card:0", "open:B", "card:1"]);
  let menuOpen = $state(true);

  /** Snooze or finish the open thread from its menu: the menu and thread close, and its card joins up again. */
  export function closeFromMenu(): void {
    menuOpen = false;
    chunks = ["card:0"];
  }
</script>

{#each chunks as chunk (chunk)}
  <div data-chunk={chunk}>
    {#if chunk.startsWith("open:") && menuOpen}
      <div class="relative">
        <MenuSheet
          label="Snooze until"
          role="menu"
          onClose={() => {
            menuOpen = false;
          }}
          anchored={() => ""}
        >
          <button type="button">Tomorrow</button>
        </MenuSheet>
      </div>
    {/if}
  </div>
{/each}
