<script setup lang="ts">
import Skeleton from '@/components/ui/Skeleton.vue'
// One desktop debt table row.
</script>

<template>
  <tr
    data-ds="Debt Table Row"
    data-ds-kind="Loading"
    data-ds-selected="false"
    class="border-b border-line-divider last:border-b-0"
  >
    <td class="px-6 py-4"><Skeleton class="size-4" /></td>
    <td class="px-6 py-4"><Skeleton class="w-40" /></td>
    <td class="px-6 py-4"><Skeleton class="mx-auto w-8" /></td>
    <td class="px-6 py-4"><Skeleton class="ml-auto w-24" /></td>
    <td class="px-6 py-4"><Skeleton shape="Block" class="mx-auto h-9 w-20" /></td>
  </tr>
</template>
