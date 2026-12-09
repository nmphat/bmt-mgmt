<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, ref, watch } from 'vue'
import { ChevronDown, Search, X } from 'lucide-vue-next'

// Multi-select dropdown with a search box, for filters like "sessions of any of these people". The panel holds a native
// checkbox per option (keyboard and screen-reader friendly), selected options are also shown as removable chips under the
// trigger so the current filter is always visible. Matching ignores case and Vietnamese diacritics.
export interface ComboOption {
  value: string
  label: string
}

const props = withDefaults(
  defineProps<{
    options: ComboOption[]
    label: string
    searchPlaceholder?: string
    emptyText?: string
    clearLabel?: string
    doneLabel?: string
    removeLabel?: (label: string) => string
  }>(),
  {
    searchPlaceholder: '',
    emptyText: '',
    clearLabel: 'Clear',
    doneLabel: 'Done',
    removeLabel: (label: string) => `Remove ${label}`,
  },
)

const model = defineModel<string[]>({ default: () => [] })

const open = ref(false)
const search = ref('')
const root = ref<HTMLElement | null>(null)
const trigger = ref<HTMLButtonElement | null>(null)
const searchInput = ref<HTMLInputElement | null>(null)

const fold = (s: string) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/đ/g, 'd').toLowerCase()

const selectedSet = computed(() => new Set(model.value))
const filtered = computed(() => {
  const q = fold(search.value.trim())
  const list = q ? props.options.filter((o) => fold(o.label).includes(q)) : props.options
  // selected first so the current choice is on top, then the given order
  return [
    ...list.filter((o) => selectedSet.value.has(o.value)),
    ...list.filter((o) => !selectedSet.value.has(o.value)),
  ]
})
const selectedOptions = computed(() =>
  model.value
    .map((v) => props.options.find((o) => o.value === v))
    .filter((o): o is ComboOption => !!o),
)

function toggle(value: string) {
  model.value = selectedSet.value.has(value)
    ? model.value.filter((v) => v !== value)
    : [...model.value, value]
}
function clear() {
  model.value = []
}

async function openPanel() {
  open.value = true
  await nextTick()
  searchInput.value?.focus()
}
function closePanel(returnFocus = true) {
  if (!open.value) return
  open.value = false
  search.value = ''
  if (returnFocus) trigger.value?.focus()
}
function onDocumentPointer(event: Event) {
  if (open.value && root.value && !root.value.contains(event.target as Node)) closePanel(false)
}
watch(open, (isOpen) => {
  if (isOpen) document.addEventListener('pointerdown', onDocumentPointer)
  else document.removeEventListener('pointerdown', onDocumentPointer)
})
onBeforeUnmount(() => document.removeEventListener('pointerdown', onDocumentPointer))
</script>

<template>
  <div ref="root" data-ds="Multi Select Combobox" class="relative flex flex-col gap-2">
    <button
      ref="trigger"
      type="button"
      data-testid="combo-trigger"
      aria-haspopup="dialog"
      :aria-expanded="open"
      class="inline-flex min-h-11 w-full items-center justify-between gap-2 rounded-control border border-line-divider bg-surface-card px-3 text-sm font-bold text-fg-secondary transition hover:bg-surface-subtle focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus focus-visible:ring-offset-2"
      @click="open ? closePanel() : openPanel()"
    >
      <span class="truncate">{{ label }}</span>
      <span class="flex items-center gap-2">
        <span
          v-if="model.length > 0"
          data-testid="combo-count"
          class="rounded-full bg-surface-brand-subtle px-2 text-xs tabular-nums text-fg-brand"
          >{{ model.length }}</span
        >
        <ChevronDown
          aria-hidden="true"
          class="size-4 transition"
          :class="open ? 'rotate-180' : ''"
        />
      </span>
    </button>

    <div v-if="selectedOptions.length > 0" data-testid="combo-chips" class="flex flex-wrap gap-2">
      <span
        v-for="option in selectedOptions"
        :key="option.value"
        class="inline-flex min-h-9 items-center gap-1 rounded-full border border-line-brand-emphasis bg-surface-brand-subtle pl-3 text-sm font-bold text-fg-brand"
      >
        {{ option.label }}
        <button
          type="button"
          :aria-label="removeLabel(option.label)"
          class="inline-flex size-11 -my-1 items-center justify-center rounded-full focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus"
          @click="toggle(option.value)"
        >
          <X aria-hidden="true" class="size-4" />
        </button>
      </span>
    </div>

    <div
      v-if="open"
      role="dialog"
      :aria-label="label"
      data-testid="combo-panel"
      class="absolute left-0 right-0 top-12 z-30 flex max-h-[40dvh] flex-col sm:max-h-[60vh] overflow-hidden rounded-xl border border-line-divider bg-surface-card shadow-lg sm:right-auto sm:w-80"
      @keydown.esc.stop="closePanel()"
    >
      <div class="relative border-b border-line-divider p-2">
        <Search
          aria-hidden="true"
          class="pointer-events-none absolute left-5 top-1/2 size-4 -translate-y-1/2 text-fg-muted"
        />
        <input
          ref="searchInput"
          v-model="search"
          type="search"
          data-testid="combo-search"
          :placeholder="searchPlaceholder"
          :aria-label="searchPlaceholder || label"
          class="h-control-md w-full rounded-control border border-line-divider bg-surface-card pl-9 pr-3 text-base text-fg-primary focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus"
        />
      </div>
      <div
        role="group"
        :aria-label="label"
        class="min-h-0 flex-1 overflow-y-auto overscroll-contain py-1"
      >
        <label
          v-for="option in filtered"
          :key="option.value"
          data-testid="combo-option"
          class="flex min-h-11 cursor-pointer items-center gap-3 px-4 text-sm font-semibold text-fg-primary hover:bg-surface-subtle"
        >
          <input
            type="checkbox"
            :checked="selectedSet.has(option.value)"
            class="size-5 shrink-0 cursor-pointer accent-surface-brand"
            @change="toggle(option.value)"
          />
          <span class="truncate">{{ option.label }}</span>
        </label>
        <p v-if="filtered.length === 0" class="px-4 py-6 text-center text-sm text-fg-muted">
          {{ emptyText }}
        </p>
      </div>
      <div class="flex items-center justify-between gap-2 border-t border-line-divider p-2">
        <button
          type="button"
          data-testid="combo-clear"
          :disabled="model.length === 0"
          class="min-h-11 rounded-control px-3 text-sm font-bold text-fg-secondary hover:bg-surface-subtle focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus disabled:cursor-not-allowed disabled:opacity-50"
          @click="clear"
        >
          {{ clearLabel }}
        </button>
        <button
          type="button"
          data-testid="combo-done"
          class="min-h-11 rounded-control bg-surface-brand px-4 text-sm font-bold text-fg-on-brand focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus focus-visible:ring-offset-2"
          @click="closePanel()"
        >
          {{ doneLabel }}
        </button>
      </div>
    </div>
  </div>
</template>
