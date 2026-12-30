<!-- @component Settings › Labels: one list of the labels (Gmail's categories too), nested as their names are, each renamed by clicking its name, with switches for the sidebar and inbox bundles and a button for its place, color and icon; the todo tags that name no label sit in it where their label would, each row a button that makes the tag a label; New label makes one. -->
<script lang="ts">
  import { isLocalId } from "@inbox/shared/account-queue";
  import {
    labelNameError,
    leafName,
    nestedName,
    parentName,
  } from "@inbox/shared/label-names";
  import { isCategory } from "@inbox/shared/label-prefs";
  import { labelTone } from "@inbox/shared/themes";
  import Check from "@lucide/svelte/icons/check";
  import Plus from "@lucide/svelte/icons/plus";
  import { tick } from "svelte";
  import type { GmailLabel } from "../../gmail/types";
  import {
    LABEL_COLORS,
    type LabelColor,
    labelSettingsRows,
    labelTree,
  } from "../../labels";
  import { getMailState } from "../../mail-state.svelte";
  import FieldError from "../field-error.svelte";
  import LabelMark from "../label-mark.svelte";
  import LabelSettingsButton from "../label-settings-button.svelte";

  const mail = getMailState();
  const toggle =
    "w-10 h-6 shrink-0 appearance-none rounded-full bg-border-strong checked:bg-accent relative cursor-pointer transition-colors duration-200 before:content-[''] before:absolute before:top-0.5 before:left-0.5 before:w-5 before:h-5 before:rounded-full before:bg-surface-raised checked:before:bg-on-accent before:shadow before:transition-transform before:duration-200 checked:before:translate-x-4";
  const columns =
    "grid grid-cols-[minmax(0,1fr)_3.5rem_3.5rem_2.5rem] items-center gap-x-2";

  const rows = $derived(labelSettingsRows(mail.userLabels, mail.unlabeledTags));
  const parentChoices = $derived(
    labelTree(mail.labels).map((node) => node.label),
  );
  let list = $state<HTMLElement | null>(null);

  let creating = $state(false);
  let newName = $state("");
  let newParent = $state("");
  let newColor = $state.raw<LabelColor | null>(null);
  let newError = $state<string | null>(null);

  function create() {
    const name = nestedName(newParent === "" ? null : newParent, newName);
    newError = labelNameError(mail.labels, name);
    if (newError) return;
    mail.createLabel(
      name,
      newColor === null
        ? undefined
        : {
            backgroundColor: newColor.backgroundColor,
            textColor: newColor.textColor,
          },
    );
    creating = false;
    newName = "";
    newParent = "";
    newColor = null;
  }

  // the label being renamed in its row, by id, with the name as typed and why it can't be used.
  let renaming = $state<string | null>(null);
  let draftName = $state("");
  let renameError = $state<string | null>(null);

  function startRename(label: GmailLabel) {
    renaming = label.id;
    draftName = leafName(label.name);
    renameError = null;
  }

  // ends the rename, putting the focus back on the name it started from.
  function endRename(labelId: string) {
    renaming = null;
    renameError = null;
    void tick().then(() =>
      list
        ?.querySelector<HTMLElement>(
          `[data-label-id="${CSS.escape(labelId)}"] [data-rename]`,
        )
        ?.focus(),
    );
  }

  // keeps the typed name unless it can't be used, when the field stays open saying why.
  function commitRename(label: GmailLabel, refocus: boolean) {
    const name = nestedName(parentName(label.name), draftName);
    if (name !== label.name) {
      renameError = labelNameError(mail.labels, name, label.id);
      if (renameError) return;
      mail.renameLabel(label.id, name);
    }
    if (refocus) endRename(label.id);
    else {
      renaming = null;
      renameError = null;
    }
  }

  // the label just made from a tag, whose name takes the focus its tag row had, again when
  // Gmail's id replaces the local one and the row is drawn anew.
  let focusName = $state<string | null>(null);

  $effect(() => {
    const name = focusName;
    const row = rows.find(
      (entry) => entry.kind === "label" && entry.label.name === name,
    );
    if (name === null || row?.kind !== "label") return;
    const labelId = row.label.id;
    void tick().then(() => {
      const active = document.activeElement;
      if (active === null || active === document.body) {
        list
          ?.querySelector<HTMLElement>(
            `[data-label-id="${CSS.escape(labelId)}"] [data-rename]`,
          )
          ?.focus();
      }
      if (!isLocalId(labelId)) focusName = null;
    });
  });

  function makeLabel(name: string) {
    // the row goes, so focus would fall to the page.
    (document.activeElement as HTMLElement | null)?.blur();
    focusName = name;
    mail.createLabel(name);
  }

  const select =
    "h-8 px-2.5 rounded-xl border border-border bg-field text-[13px] font-medium outline-none focus:border-focus";
  const textInput =
    "h-8 min-w-0 px-2.5 rounded-xl border border-border-strong bg-field text-sm outline-none focus:border-focus focus:ring-1 focus:ring-focus aria-invalid:border-danger aria-invalid:ring-1 aria-invalid:ring-danger";
</script>

{#snippet palette(chosen: string | null, onPick: (color: LabelColor) => void)}
  {@const chosenTone = chosen === null ? null : labelTone(chosen)}
  <fieldset aria-label="Color" class="flex flex-wrap gap-1.5">
    {#each LABEL_COLORS as color (color.tone)}
      <button
        type="button"
        aria-pressed={chosenTone === color.tone}
        aria-label={`Color ${color.tone}`}
        onclick={() => onPick(color)}
        class="w-6 h-6 rounded-full flex items-center justify-center text-surface ring-offset-2 ring-offset-surface aria-pressed:ring-2 aria-pressed:ring-focus"
        style:background-color={`var(--color-label-${color.tone})`}
      >
        {#if chosenTone === color.tone}
          <Check class="w-3.5 h-3.5" aria-hidden="true" />
        {/if}
      </button>
    {/each}
  </fieldset>
{/snippet}

<div class="h-16 flex items-center gap-3">
  <h1 class="flex-1 text-xl leading-7 font-semibold tracking-[-0.01em]">
    Labels
  </h1>
  <button
    type="button"
    onclick={() => {
      creating = true;
      newError = null;
    }}
    class="h-9 flex items-center gap-2 pl-3 pr-3.5 rounded-full bg-accent text-on-accent text-sm font-semibold hover:brightness-110 transition"
  >
    <Plus class="w-4 h-4" aria-hidden="true" />
    New label
  </button>
</div>

{#if creating}
  <form
    aria-label="New label"
    onsubmit={(event) => {
      event.preventDefault();
      create();
    }}
    class="mb-4 rounded-panel bg-surface-raised shadow-pop p-4 flex flex-col gap-3"
  >
    <div class="flex items-center gap-3">
      <label for="new-label-name" class="w-24 text-sm font-medium">Name</label>
      <span class="relative flex-1 min-w-0 flex">
        <input
          id="new-label-name"
          type="text"
          aria-invalid={newError !== null}
          aria-describedby={newError ? "new-label-error" : undefined}
          {@attach (input: HTMLInputElement) => input.focus()}
          bind:value={newName}
          oninput={() => (newError = null)}
          class={[textInput, "flex-1"]}
        >
        <FieldError id="new-label-error" message={newError} />
      </span>
    </div>
    <div class="flex items-center gap-3">
      <label for="new-label-parent" class="w-24 text-sm font-medium"
        >Nest under</label
      >
      <select id="new-label-parent" bind:value={newParent} class={select}>
        <option value="">Top level</option>
        {#each parentChoices as label (label.id)}
          <option value={label.name}>{label.name}</option>
        {/each}
      </select>
    </div>
    <div class="flex items-center gap-3">
      <span class="w-24 text-sm font-medium">Color</span>
      {@render palette(newColor?.backgroundColor ?? null, (color) => {
        newColor = color;
      })}
    </div>
    <div class="flex justify-end gap-2">
      <button
        type="button"
        onclick={() => {
          creating = false;
        }}
        class="h-9 px-3.5 rounded-full text-sm font-medium hover:bg-surface-hover"
      >
        Cancel
      </button>
      <button
        type="submit"
        class="h-9 px-3.5 rounded-full bg-accent text-on-accent text-sm font-semibold hover:brightness-110 disabled:opacity-60"
      >
        Make label
      </button>
    </div>
  </form>
{/if}

{#if rows.length === 0}
  <p class="pt-12 text-center text-text-secondary">
    No labels yet. Make one to sort mail into it.
  </p>
{:else}
  <section
    aria-labelledby="labels-list"
    class="rounded-panel bg-surface shadow-card px-5 pt-3.5 pb-3"
  >
    <h2 id="labels-list" class="sr-only">Your labels</h2>
    <div
      aria-hidden="true"
      class={[columns, "pb-1.5 text-xs font-semibold text-text-secondary"]}
    >
      <span></span>
      <span class="text-center">Sidebar</span>
      <span class="text-center">Bundle</span>
      <span></span>
    </div>
    <ul bind:this={list} class="flex flex-col text-sm">
      {#each rows as row (row.kind === "label"
        ? row.label.id
        : `#${row.tag.label}`)}
        {#if row.kind === "label"}
          {@const label = row.label}
          {@const prefs = mail.labelPrefs.get(label.id)}
          <li
            data-label-id={label.id}
            class={[columns, "min-h-11 border-t border-separator"]}
          >
            <span
              class="flex items-center gap-3 min-w-0 py-1.5"
              style:padding-left={`${row.depth * 24}px`}
            >
              <LabelMark {label} size={28} />
              {#if renaming === label.id}
                <span class="relative flex-1 min-w-0 flex">
                  <input
                    type="text"
                    aria-label={`Name of ${label.name}`}
                    aria-invalid={renameError !== null}
                    aria-describedby={renameError ? "rename-error" : undefined}
                    bind:value={draftName}
                    {@attach (input: HTMLInputElement) => {
                      input.focus();
                      input.select();
                    }}
                    oninput={() => (renameError = null)}
                    onkeydown={(event) => {
                      if (event.key === "Enter") {
                        event.preventDefault();
                        commitRename(label, true);
                      } else if (event.key === "Escape") {
                        event.preventDefault();
                        endRename(label.id);
                      }
                    }}
                    onblur={() => {
                      if (renaming === label.id) commitRename(label, false);
                    }}
                    class="h-8 w-56 max-w-full -ml-2 px-2 rounded-lg border border-focus bg-field text-sm outline-none ring-1 ring-focus aria-invalid:border-danger aria-invalid:ring-danger"
                  >
                  <FieldError id="rename-error" message={renameError} />
                </span>
              {:else if isCategory(label.id)}
                <span class="truncate" title={label.name}>{row.leaf}</span>
              {:else}
                <button
                  type="button"
                  data-rename
                  aria-label={`Rename ${label.name}`}
                  title="Rename"
                  onclick={() => startRename(label)}
                  class="min-w-0 h-8 -ml-2 px-2 rounded-lg text-left truncate cursor-text hover:bg-surface-hover transition-colors"
                >
                  {row.leaf}
                </button>
              {/if}
            </span>
            <span class="flex justify-center">
              <input
                type="checkbox"
                role="switch"
                aria-label={`Show ${label.name} in the sidebar`}
                aria-checked={prefs?.sidebar ?? true}
                checked={prefs?.sidebar ?? true}
                onchange={(event) =>
                  void mail.setLabelPrefs(label.id, {
                    sidebar: event.currentTarget.checked,
                  })}
                class={toggle}
              >
            </span>
            <span class="flex justify-center">
              <input
                type="checkbox"
                role="switch"
                aria-label={`Bundle ${label.name} in the inbox`}
                aria-checked={prefs?.bundle ?? true}
                checked={prefs?.bundle ?? true}
                onchange={(event) =>
                  void mail.setLabelPrefs(label.id, {
                    bundle: event.currentTarget.checked,
                  })}
                class={toggle}
              >
            </span>
            <span class="flex justify-center">
              {#if !isCategory(label.id)}
                <LabelSettingsButton {label} name={label.name} inList />
              {/if}
            </span>
          </li>
        {:else}
          <li class="border-t border-separator">
            <button
              type="button"
              aria-label={`Make label ${row.tag.label}`}
              onclick={() => makeLabel(row.tag.label)}
              class="w-[calc(100%+1rem)] min-h-10 flex items-center gap-3 -mx-2 px-2 my-0.5 rounded-xl text-left hover:bg-surface-hover transition-colors"
            >
              <span class="flex items-center gap-3 flex-1 min-w-0">
                <span
                  aria-hidden="true"
                  class="w-7 h-7 shrink-0 flex items-center justify-center rounded-full border border-dashed border-border-strong text-accent-strong"
                >
                  <Plus class="w-3.5 h-3.5" />
                </span>
                <span class="truncate text-text-secondary">#{row.tag.tag}</span>
              </span>
              <span
                aria-hidden="true"
                class="shrink-0 pr-2.5 text-[13px] font-medium text-accent-strong"
              >
                Make label
              </span>
            </button>
          </li>
        {/if}
      {/each}
    </ul>
  </section>
{/if}
