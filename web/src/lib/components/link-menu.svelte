<!-- @component a link's menu in the composer, floating where it was held or right-clicked (or at the caret for the menu key), even at phone width, where a sheet would cover the keyboard: the link's address, then Open, Edit and Remove link. The arrow keys move through them; Escape, Back or a press away closes it. -->
<script lang="ts">
  import ExternalLink from "@lucide/svelte/icons/external-link";
  import Pencil from "@lucide/svelte/icons/pencil";
  import Unlink from "@lucide/svelte/icons/unlink";
  import { menuIcon, menuItem, menuPanel } from "./menu";
  import { closeMenu } from "./menu-motion";
  import { portal } from "./phone";
  import { popover } from "./popover";

  /** what the menu does with the link. */
  type LinkAction = "open" | "edit" | "remove";

  let {
    href,
    x,
    y,
    focusFirst,
    onPick,
    onClose,
  }: {
    /** the link's address */
    href: string;
    /** where it opens, in window pixels */
    x: number;
    /** where it opens, in window pixels */
    y: number;
    /** whether keyboard focus moves into it (opened from the keyboard) */
    focusFirst: boolean;
    /** run action `action` on the link, before the menu closes */
    onPick: (action: LinkAction) => void;
    /** close it */
    onClose: () => void;
  } = $props();

  const ITEMS = [
    { id: "open", label: "Open", icon: ExternalLink },
    { id: "edit", label: "Edit", icon: Pencil },
    { id: "remove", label: "Remove link", icon: Unlink },
  ] as const;

  let menu = $state<HTMLDivElement>();
  let above = $state(false);

  $effect(() => {
    if (focusFirst)
      menu?.querySelector<HTMLElement>("[role=menuitem]")?.focus();
  });

  function pick(action: LinkAction): void {
    onPick(action);
    onClose();
  }

  function onKeydown(event: KeyboardEvent): void {
    if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
    event.preventDefault();
    const items = [
      ...(menu?.querySelectorAll<HTMLElement>("[role=menuitem]") ?? []),
    ];
    const at = items.indexOf(document.activeElement as HTMLElement);
    const step = event.key === "ArrowDown" ? 1 : -1;
    items[(at + step + items.length) % items.length]?.focus();
  }
</script>

<div class="contents">
  <div
    {@attach portal}
    style:left={`${x}px`}
    style:top={`${y}px`}
    class="fixed z-50 w-0 h-0"
  >
    <!-- svelte-ignore a11y_click_events_have_key_events: the handler only keeps clicks from reaching the editor behind -->
    <div
      bind:this={menu}
      out:closeMenu|global
      {@attach popover({
        onClose,
        onPlace: (placed) => {
          above = placed;
        },
        fit: true,
      })}
      role="menu"
      tabindex="-1"
      aria-label="Link"
      onclick={(event) => event.stopPropagation()}
      onkeydown={onKeydown}
      class={[
        menuPanel,
        "absolute left-0 w-max min-w-[200px] max-w-[calc(100vw-2rem)] flex flex-col outline-none",
        above ? "bottom-2" : "top-2",
      ]}
    >
      <p
        class="px-3 pt-1 pb-1.5 text-xs text-text-secondary truncate"
        title={href}
      >
        {href}
      </p>
      {#each ITEMS as item (item.id)}
        <button
          type="button"
          role="menuitem"
          onclick={() => pick(item.id)}
          class={menuItem}
        >
          <item.icon class={menuIcon} aria-hidden="true" />
          {item.label}
        </button>
      {/each}
    </div>
  </div>
</div>
