<!-- @component Why a field's value can't be used: a small bubble pointing up at the field, laid over what's below so nothing moves. Its parent must be positioned (`relative`); give the field `aria-describedby` with the same id. -->
<script lang="ts">
  let {
    id,
    message,
  }: {
    /** the bubble's id, for the field's `aria-describedby` */
    id: string;
    /** what's wrong, or null to show nothing */
    message: string | null;
  } = $props();
</script>

<span
  role="alert"
  class="absolute left-0 top-full z-20 mt-1.5 pointer-events-none empty:hidden"
>
  {#if message}
    <span
      {id}
      class="relative block w-max max-w-72 px-2.5 py-1.5 rounded-lg bg-danger text-on-danger text-xs font-medium shadow-pop before:content-[''] before:absolute before:-top-1 before:left-3 before:w-2 before:h-2 before:rotate-45 before:bg-danger"
    >
      {message}
    </span>
  {/if}
</span>
