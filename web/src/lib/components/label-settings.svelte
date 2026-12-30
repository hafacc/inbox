<!-- @component One label's settings: its name, its place (nested under another label), color and icon (user labels only; Gmail's categories keep theirs), shown in the sidebar, and bundled in the inbox. Used in a popover from the bundle, the label view and the Labels settings page, whose rows have the name and switches. -->
<script lang="ts">
  import {
    compareLabelNames,
    labelNameError,
    leafName,
    nestedName,
    parentName,
  } from "@inbox/shared/label-names";
  import { isCategory, LABEL_ICONS, NO_ICON } from "@inbox/shared/label-prefs";
  import { labelTone } from "@inbox/shared/themes";
  import Ban from "@lucide/svelte/icons/ban";
  import Check from "@lucide/svelte/icons/check";
  import { onDestroy } from "svelte";
  import type { GmailLabel } from "../gmail/types";
  import { LABEL_COLORS, type LabelColor } from "../labels";
  import { getMailState } from "../mail-state.svelte";
  import FieldError from "./field-error.svelte";
  import type { IconType } from "./icons";
  import { LABEL_ICON_COMPONENTS } from "./label-icons";
  import Switch from "./switch.svelte";

  let {
    label,
    showIcons = true,
    naming = true,
    switches = true,
  }: {
    /** the label */
    label: GmailLabel;
    /** whether the icon picker shows */
    showIcons?: boolean;
    /** whether the name field shows */
    naming?: boolean;
    /** whether the sidebar and bundle switches show */
    switches?: boolean;
  } = $props();

  const mail = getMailState();
  const prefs = $derived(
    mail.labelPrefs.get(label.id) ?? {
      sidebar: true,
      bundle: true,
      icon: null,
    },
  );
  const groupId = $props.id();
  const editable = $derived(!isCategory(label.id));
  const tone = $derived(labelTone(label.color?.backgroundColor));
  let draftName = $state("");
  let error = $state<string | null>(null);
  // which field the refused name came from, so its bubble points at that field.
  let errorFrom = $state<"name" | "parent">("name");

  $effect.pre(() => {
    draftName = leafName(label.name);
  });

  // labels it may be nested under: any user label but itself and those inside it.
  const parentChoices = $derived(
    mail.labels
      .filter(
        (candidate) =>
          candidate.type === "user" &&
          candidate.id !== label.id &&
          !candidate.name
            .toLowerCase()
            .startsWith(`${label.name.toLowerCase()}/`),
      )
      .map((candidate) => candidate.name)
      .sort(compareLabelNames),
  );

  function rename(
    parent = parentName(label.name),
    from: "name" | "parent" = "name",
  ) {
    const newName = nestedName(parent, draftName);
    if (newName === label.name) return;
    const problem = labelNameError(mail.labels, newName, label.id);
    if (problem) {
      error = problem;
      errorFrom = from;
      return;
    }
    error = null;
    mail.renameLabel(label.id, newName);
  }

  // closing the popover (Escape, a press outside, Back) keeps a changed name, as leaving the field does.
  onDestroy(() => rename());

  function recolor(color: LabelColor) {
    mail.patchLabels([
      {
        id: label.id,
        patch: {
          color: {
            backgroundColor: color.backgroundColor,
            textColor: color.textColor,
          },
        },
      },
    ]);
  }

  function set(patch: { sidebar?: boolean; bundle?: boolean; icon?: string }) {
    void mail
      .setLabelPrefs(label.id, patch)
      .catch((error) => console.error("label settings save failed", error));
  }
</script>

{#snippet choice(id: string | null, name: string, Icon: IconType | undefined)}
  <label
    title={name}
    class={[
      "w-8 h-8 rounded-full flex items-center justify-center cursor-pointer transition-colors has-[:focus-visible]:outline-2 has-[:focus-visible]:outline-accent",
      prefs.icon === id
        ? "bg-accent text-on-accent"
        : "text-text-secondary hover:bg-surface-hover hover:text-text",
    ]}
  >
    <input
      type="radio"
      name={`${groupId}-icon`}
      class="sr-only"
      aria-label={name}
      checked={prefs.icon === id}
      onchange={() => set({ icon: id ?? NO_ICON })}
    >
    {#if Icon}
      <Icon class="w-4 h-4" aria-hidden="true" />
    {/if}
  </label>
{/snippet}

<div class="flex flex-col gap-1">
  {#if editable && naming}
    <form
      class="relative flex items-center gap-2 mx-1 mb-2"
      onsubmit={(event) => {
        event.preventDefault();
        rename();
      }}
    >
      <input
        aria-label="Label name"
        aria-invalid={error !== null && errorFrom === "name"}
        aria-describedby={error !== null && errorFrom === "name"
          ? `${groupId}-name-error`
          : undefined}
        bind:value={draftName}
        oninput={() => (error = null)}
        onblur={() => rename()}
        class="h-9 min-w-0 flex-1 px-3 rounded-xl border border-border-strong bg-field text-sm outline-none focus:border-focus focus:ring-1 focus:ring-focus aria-invalid:border-danger aria-invalid:ring-1 aria-invalid:ring-danger"
      >
      <FieldError
        id={`${groupId}-name-error`}
        message={errorFrom === "name" ? error : null}
      />
    </form>
  {/if}
  {#if editable}
    <label
      class="relative flex items-center gap-2 mx-1 mb-2 text-[13px] font-medium"
    >
      <span class="text-text-secondary">Nest under</span>
      <select
        value={parentName(label.name) ?? ""}
        aria-describedby={error !== null && errorFrom === "parent"
          ? `${groupId}-parent-error`
          : undefined}
        onchange={(event) => {
          const select = event.currentTarget;
          rename(select.value || null, "parent");
          // a refused move leaves it where it was.
          if (error !== null) select.value = parentName(label.name) ?? "";
        }}
        class="h-9 min-w-0 flex-1 px-2.5 rounded-xl border border-border bg-field text-[13px] font-medium outline-none focus:border-focus"
      >
        <option value="">Top level</option>
        {#each parentChoices as choice (choice)}
          <option value={choice}>{choice}</option>
        {/each}
      </select>
      <FieldError
        id={`${groupId}-parent-error`}
        message={errorFrom === "parent" ? error : null}
      />
    </label>
    <fieldset aria-label="Color" class="flex flex-wrap gap-1.5 px-1 pb-2">
      {#each LABEL_COLORS as color (color.tone)}
        <button
          type="button"
          aria-pressed={tone === color.tone}
          aria-label={`Color ${color.tone}`}
          onclick={() => recolor(color)}
          class="w-7 h-7 rounded-full flex items-center justify-center text-surface ring-offset-2 ring-offset-surface-raised aria-pressed:ring-2 aria-pressed:ring-focus"
          style:background-color={`var(--color-label-${color.tone})`}
        >
          {#if tone === color.tone}
            <Check class="w-3.5 h-3.5" aria-hidden="true" />
          {/if}
        </button>
      {/each}
    </fieldset>
  {/if}
  {#if switches}
    <Switch
      label="Show in sidebar"
      checked={prefs.sidebar}
      onchange={(checked) => set({ sidebar: checked })}
    />
    <Switch
      label="Bundle in inbox"
      hint="Three or more threads fold into one row."
      checked={prefs.bundle}
      onchange={(checked) => set({ bundle: checked })}
    />
  {/if}
  {#if showIcons && editable}
    <div
      id={`${groupId}-icons`}
      class={[
        switches ? "mt-2" : "",
        "px-1 text-[13px] font-semibold text-text-secondary",
      ]}
    >
      Icon
    </div>
    <div
      role="radiogroup"
      aria-labelledby={`${groupId}-icons`}
      class="mt-1.5 grid grid-cols-8 gap-1"
    >
      {@render choice(null, "No icon", Ban)}
      {#each LABEL_ICONS as icon (icon.id)}
        {@render choice(icon.id, icon.name, LABEL_ICON_COMPONENTS[icon.id])}
      {/each}
    </div>
  {/if}
</div>
