<!-- @component for specs: an icon standing in for Lucide's, whose own context lookups need the app's Svelte. -->
<script lang="ts">
  let { class: className = "" }: { class?: unknown } = $props();
</script>

<svg class={String(className)} aria-hidden="true"></svg>
