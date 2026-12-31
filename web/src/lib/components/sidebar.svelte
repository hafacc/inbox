<!-- @component The mailbox list beside the list wider than a phone: hideable to a rail of icons that widens again on hover, like latr's. -->
<script lang="ts">
  import ChevronRight from "@lucide/svelte/icons/chevron-right";
  import Inbox from "@lucide/svelte/icons/inbox";
  import ListPlus from "@lucide/svelte/icons/list-plus";
  import PanelLeftClose from "@lucide/svelte/icons/panel-left-close";
  import PanelLeftOpen from "@lucide/svelte/icons/panel-left-open";
  import PenLine from "@lucide/svelte/icons/pen-line";
  import { onMount } from "svelte";
  import { cubicOut } from "svelte/easing";
  import { prefersReducedMotion } from "svelte/motion";
  import { slide } from "svelte/transition";
  import { getComposeHub } from "../compose/compose-hub.svelte";
  import { getMailState } from "../mail-state.svelte";
  import { keyTitle } from "../shortcuts";
  import { sameView, VIEW_TITLES, type View } from "../views";
  import IndicatorDot from "./indicator-dot.svelte";
  import LabelMark from "./label-mark.svelte";
  import { mailboxList } from "./mailboxes.svelte";
  import SidebarAccount from "./sidebar-account.svelte";

  let {
    collapsed,
    onToggleCollapsed,
    onSignOut,
    onSettings,
  }: {
    collapsed: boolean;
    onToggleCollapsed: () => void;
    onSignOut: () => void;
    onSettings: () => void;
  } = $props();

  const mail = getMailState();
  const hub = getComposeHub();

  const mailboxes = mailboxList(mail, hub);
  const counts = $derived(mailboxes.counts);
  const visibleMailboxes = $derived(mailboxes.shown);

  const LABELS_HIDDEN_KEY = "inbox:sidebar-labels-hidden";
  // Whether the Labels section is folded away, remembered on this device.
  let labelsHidden = $state(false);
  const motion = $derived(prefersReducedMotion.current ? 0 : 200);

  onMount(() => {
    try {
      labelsHidden = localStorage.getItem(LABELS_HIDDEN_KEY) === "1";
    } catch {
      // Storage can be blocked; the section just starts open.
    }
  });

  function toggleLabels() {
    labelsHidden = !labelsHidden;
    try {
      localStorage.setItem(LABELS_HIDDEN_KEY, labelsHidden ? "1" : "0");
    } catch {
      // Not remembered, but still folded for now.
    }
  }

  const expandedOnly =
    "group-data-[collapsed=true]/sidebar:hidden group-data-[collapsed=true]/sidebar:group-hover/sidebar:inline";

  function isActive(view: View): boolean {
    return sameView(mail.view, view);
  }

  function show(view: View): void {
    mail.pickView(view);
  }
</script>

<aside
  data-collapsed={collapsed}
  class="group/sidebar hidden sm:flex flex-col fixed inset-y-0 left-0 z-20 bg-sidebar transition-[width,box-shadow] duration-200 ease-out w-60 data-[collapsed=true]:w-16 data-[collapsed=true]:hover:w-60 data-[collapsed=true]:hover:shadow-raised overflow-hidden px-3 pb-safe-4"
>
  <div
    class="h-16 shrink-0 flex items-center gap-3 px-3 group-data-[collapsed=true]/sidebar:px-0 group-data-[collapsed=true]/sidebar:group-hover/sidebar:px-3"
  >
    <span
      class={[
        "w-7 h-7 shrink-0 rounded-full bg-accent text-on-accent items-center justify-center flex",
        "group-data-[collapsed=true]/sidebar:hidden group-data-[collapsed=true]/sidebar:group-hover/sidebar:flex",
      ]}
      aria-hidden="true"
    >
      <Inbox class="w-4 h-4" />
    </span>
    <span class={["text-base font-semibold tracking-[-0.01em]", expandedOnly]}>
      Inbox
    </span>
    <button
      type="button"
      onclick={onToggleCollapsed}
      class="ml-auto group-data-[collapsed=true]/sidebar:ml-0 group-data-[collapsed=true]/sidebar:group-hover/sidebar:ml-auto w-7 h-7 group-data-[collapsed=true]/sidebar:w-10 group-data-[collapsed=true]/sidebar:h-10 group-data-[collapsed=true]/sidebar:group-hover/sidebar:w-7 group-data-[collapsed=true]/sidebar:group-hover/sidebar:h-7 shrink-0 flex items-center justify-center rounded-full text-text-secondary hover:bg-sidebar-hover hover:text-text transition-colors"
      aria-label={collapsed ? "Expand sidebar" : "Collapse sidebar"}
      title={keyTitle(
        collapsed ? "Expand" : "Collapse",
        "[",
        hub.settings.shortcuts,
      )}
    >
      {#if collapsed}
        <PanelLeftOpen class="w-[18px] h-[18px]" />
      {:else}
        <PanelLeftClose class="w-[18px] h-[18px]" />
      {/if}
    </button>
  </div>

  <button
    type="button"
    onclick={() => hub.compose()}
    title={keyTitle("Compose", "c", hub.settings.shortcuts)}
    aria-keyshortcuts={hub.settings.shortcuts ? "c" : undefined}
    class="h-10 shrink-0 flex items-center gap-3 px-3 group-data-[collapsed=true]/sidebar:px-[calc((2.5rem-18px)/2)] group-data-[collapsed=true]/sidebar:group-hover/sidebar:px-3 rounded-full bg-accent text-on-accent text-sm font-semibold hover:bg-accent-strong transition-colors"
  >
    <PenLine class="w-[18px] h-[18px] shrink-0" aria-hidden="true" />
    <span class={["flex-1 text-left", expandedOnly]}>Compose</span>
  </button>
  {#if mail.todos.enabled}
    <button
      type="button"
      onclick={mail.newTodo}
      title={keyTitle("New todo", "n", hub.settings.shortcuts)}
      aria-keyshortcuts={hub.settings.shortcuts ? "n" : undefined}
      class="mt-2 h-10 shrink-0 flex items-center gap-3 px-3 group-data-[collapsed=true]/sidebar:px-[calc((2.5rem-18px)/2)] group-data-[collapsed=true]/sidebar:group-hover/sidebar:px-3 rounded-full bg-surface text-text text-sm font-semibold shadow-pill hover:bg-surface-hover transition-colors"
    >
      <ListPlus class="w-[18px] h-[18px] shrink-0" aria-hidden="true" />
      <span class={["flex-1 text-left", expandedOnly]}>New todo</span>
    </button>
  {/if}

  <nav
    aria-label="Mailboxes"
    class="flex-1 min-h-0 -m-1 mt-3 p-1 overflow-y-auto overflow-x-hidden [scrollbar-width:none] [&_:focus-visible]:outline-offset-[-2px]"
  >
    <div class="flex flex-col gap-0.5">
      {#each visibleMailboxes as mailbox (mailbox.kind)}
        {@const view = { kind: mailbox.kind }}
        {@const active = isActive(view)}
        {@const count = counts[mailbox.kind]}
        {@const failed = mailbox.kind === "outbox" ? hub.failedCount : 0}
        <button
          type="button"
          onclick={() => show(view)}
          aria-current={active ? "page" : undefined}
          title={VIEW_TITLES[mailbox.kind]}
          class={[
            "h-10 relative w-full flex items-center gap-3 px-3 group-data-[collapsed=true]/sidebar:px-[calc((2.5rem-18px)/2)] group-data-[collapsed=true]/sidebar:group-hover/sidebar:px-3 rounded-full text-left transition-[background-color,box-shadow,color] duration-150",
            active
              ? "bg-surface text-text font-semibold shadow-pill"
              : "text-text-secondary hover:bg-sidebar-hover hover:text-text",
          ]}
        >
          <IndicatorDot
            show={(mailbox.kind === "inbox" && Boolean(count)) || failed > 0}
            tone={failed > 0 ? "danger" : "accent"}
            ring={active ? "var(--color-surface)" : "var(--color-sidebar)"}
            class="hidden group-data-[collapsed=true]/sidebar:block group-data-[collapsed=true]/sidebar:group-hover/sidebar:hidden"
          >
            <mailbox.icon class="w-[18px] h-[18px]" aria-hidden="true" />
          </IndicatorDot>
          <span class={["flex-1 truncate", expandedOnly]}>
            {VIEW_TITLES[mailbox.kind]}
          </span>
          {#if failed > 0}
            <span
              class={[
                "min-w-5 h-5 px-1.5 inline-flex items-center justify-center rounded-full bg-danger text-on-danger text-[12px] font-semibold tabular-nums",
                "group-data-[collapsed=true]/sidebar:hidden group-data-[collapsed=true]/sidebar:group-hover/sidebar:inline-flex",
              ]}
              title={`${failed} couldn't send`}
              aria-hidden="true"
            >
              {failed}
            </span>
            <span class="sr-only">{failed} couldn't send</span>
          {:else if count}
            <span
              class={[
                "text-[13px] tabular-nums",
                active ? "" : "text-text-secondary",
                expandedOnly,
              ]}
            >
              {count}
            </span>
          {/if}
        </button>
      {/each}
    </div>

    {#if mail.sidebarLabels.length > 0}
      <button
        type="button"
        aria-expanded={!labelsHidden}
        onclick={toggleLabels}
        class={[
          "h-9 group/labels w-full mt-4 px-3 flex items-center gap-1 rounded-full text-[13px] font-semibold text-text-secondary hover:text-text transition-colors",
          "group-data-[collapsed=true]/sidebar:hidden group-data-[collapsed=true]/sidebar:group-hover/sidebar:flex",
        ]}
      >
        Labels
        <ChevronRight
          class={[
            "w-3.5 h-3.5 transition-transform duration-200",
            !labelsHidden && "rotate-90",
          ]}
          aria-hidden="true"
        />
      </button>
      <hr
        class="hidden group-data-[collapsed=true]/sidebar:block group-data-[collapsed=true]/sidebar:group-hover/sidebar:hidden w-6 h-px border-0 bg-border my-3 mx-auto"
      >
      {#if !labelsHidden || collapsed}
        <div
          class="flex flex-col gap-0.5"
          transition:slide={{ duration: motion, easing: cubicOut }}
        >
          {#each mail.sidebarLabels as label (label.id)}
            {@const view = { kind: "label" as const, labelId: label.id }}
            {@const active = isActive(view)}
            {@const count = mail.labelCounts.get(label.id)}
            <button
              type="button"
              onclick={() => show(view)}
              aria-current={active ? "page" : undefined}
              title={label.name}
              class={[
                "h-10 w-full flex items-center gap-3 px-3 group-data-[collapsed=true]/sidebar:px-[calc((2.5rem-18px)/2)] group-data-[collapsed=true]/sidebar:group-hover/sidebar:px-3 rounded-full text-left transition-[background-color,box-shadow,color] duration-150",
                active
                  ? "bg-surface text-text font-semibold shadow-pill"
                  : "text-text-secondary hover:bg-sidebar-hover hover:text-text",
              ]}
            >
              <LabelMark {label} size={18} plain />
              <span class={["flex-1 truncate", expandedOnly]}
                >{label.name}</span
              >
              {#if count}
                <span
                  class={[
                    "text-[13px] tabular-nums",
                    active ? "" : "text-text-secondary",
                    expandedOnly,
                  ]}
                >
                  {count}
                </span>
              {/if}
            </button>
          {/each}
        </div>
      {/if}
    {/if}
  </nav>

  <SidebarAccount {onSignOut} {onSettings} />
</aside>
