<script setup lang="ts">
import { computed, onMounted, reactive, ref } from 'vue'
import {
  ArrowDown,
  ArrowUp,
  Check,
  Circle,
  CircleCheck,
  GripVertical,
  Pencil,
  Plus,
  X,
} from 'lucide-vue-next'
import { useToast } from 'vue-toastification'
import { useLangStore } from '@/stores/lang'
import { useShuttleTypes } from '@/composables/useShuttleTypes'
import { formatCurrency } from '@/utils/formatters'
import type { ShuttleType } from '@/types'
import Button from '@/components/ui/Button.vue'
import EmptyState from '@/components/ui/EmptyState.vue'
import FormField from '@/components/ui/FormField.vue'
import IconButton from '@/components/ui/IconButton.vue'
import Input from '@/components/ui/Input.vue'
import SectionHeader from '@/components/ui/SectionHeader.vue'
import ListRowsSkeleton from '@/components/skeletons/ListRowsSkeleton.vue'
import SkeletonRegion from '@/components/skeletons/SkeletonRegion.vue'
import { useDelayedFlag } from '@/composables/useDelayedFlag'

const langStore = useLangStore()
const toast = useToast()
const t = computed(() => langStore.t)

const { types, loading, fetchTypes, addType, updateType, toggleActive, reorder } = useShuttleTypes()
const showSkeleton = useDelayedFlag(loading)

const showForm = ref(false)
const form = reactive({ name: '', tube_price: 0, per_tube: 12 })

onMounted(async () => {
  try {
    await fetchTypes()
  } catch (error) {
    console.error('Error loading shuttle types:', error)
  }
})

async function handleAdd() {
  try {
    await addType({
      name: form.name,
      tube_price: form.tube_price,
      per_tube: form.per_tube,
      is_active: true,
    })
    form.name = ''
    form.tube_price = 0
    form.per_tube = 12
    showForm.value = false
    toast.success(t.value('common.save'))
  } catch (error: any) {
    toast.error(error.message || t.value('shuttle.addError'))
  }
}

async function handleToggle(st: ShuttleType) {
  try {
    await toggleActive(st)
  } catch (error: any) {
    toast.error(error.message || t.value('shuttle.updateError'))
  }
}

// Inline edit: one row at a time. Enter saves, Escape cancels.
const editingId = ref<string | null>(null)
const draft = reactive({ name: '', tube_price: 0, per_tube: 12 })
const savingEdit = ref(false)

function startEdit(st: ShuttleType) {
  editingId.value = st.id
  draft.name = st.name
  draft.tube_price = st.tube_price
  draft.per_tube = st.per_tube
}
function cancelEdit() {
  editingId.value = null
}
async function saveEdit(st: ShuttleType) {
  if (savingEdit.value) return
  savingEdit.value = true
  try {
    await updateType(st.id, {
      name: draft.name,
      tube_price: draft.tube_price,
      per_tube: draft.per_tube,
    })
    editingId.value = null
    toast.success(t.value('common.save'))
  } catch (error: any) {
    toast.error(error.message || t.value('shuttle.updateError'))
  } finally {
    savingEdit.value = false
  }
}

// Reorder: up/down buttons work everywhere (touch, keyboard); drag handle is a desktop shortcut.
async function move(from: number, to: number) {
  try {
    await reorder(from, to)
  } catch (error: any) {
    toast.error(error.message || t.value('shuttle.reorderError'))
  }
}
const dragFrom = ref<number | null>(null)
const dragOver = ref<number | null>(null)
function onDragStart(i: number, e: DragEvent) {
  dragFrom.value = i
  e.dataTransfer?.setData('text/plain', String(i))
  if (e.dataTransfer) e.dataTransfer.effectAllowed = 'move'
}
function onDrop(i: number) {
  const from = dragFrom.value
  dragFrom.value = null
  dragOver.value = null
  if (from !== null) void move(from, i)
}
</script>

<template>
  <section class="mt-6 rounded-xl border border-line-divider bg-surface-card shadow-sm">
    <SectionHeader variant="Plain Title" :title="t('shuttle.catalogTitle')">
      <template #actions>
        <Button
          size="Default"
          variant="Ghost"
          :leading-icon="showForm ? X : Plus"
          @click="showForm = !showForm"
        >
          {{ t('shuttle.addType') }}
        </Button>
      </template>
    </SectionHeader>

    <form
      v-if="showForm"
      class="grid gap-3 border-b border-line-divider bg-surface-subtle px-5 py-4 sm:grid-cols-2"
      @submit.prevent="handleAdd"
    >
      <FormField :label="t('shuttle.type')" label-style="Caps" v-slot="{ controlProps }">
        <Input v-model="form.name" v-bind="controlProps" size="Default" required />
      </FormField>
      <FormField :label="t('shuttle.tubePrice')" label-style="Caps" v-slot="{ controlProps }">
        <Input
          v-model.number="form.tube_price"
          v-bind="controlProps"
          size="Default"
          type="number"
          min="0"
          step="1000"
          required
        />
      </FormField>
      <FormField :label="t('shuttle.perTube')" label-style="Caps" v-slot="{ controlProps }">
        <Input
          v-model.number="form.per_tube"
          v-bind="controlProps"
          size="Default"
          type="number"
          min="1"
          required
        />
      </FormField>
      <div class="flex items-end">
        <Button type="submit" size="Default" class="w-full sm:w-auto">
          {{ t('common.save') }}
        </Button>
      </div>
    </form>

    <SkeletonRegion v-if="loading">
      <ListRowsSkeleton v-if="showSkeleton" :count="4" />
    </SkeletonRegion>
    <EmptyState v-else-if="types.length === 0" align="Left" size="Small">
      {{ t('shuttle.catalogEmpty') }}
    </EmptyState>
    <div v-else>
      <div
        v-for="(st, i) in types"
        :key="st.id"
        :data-testid="`shuttle-row-${i}`"
        :class="[
          'flex flex-wrap items-center gap-x-3 gap-y-2 border-b border-line-subtle px-5 py-4 last:border-b-0',
          dragOver === i && dragFrom !== null && dragFrom !== i && 'bg-surface-subtle',
          !st.is_active && editingId !== st.id && 'opacity-70',
        ]"
        @dragover.prevent="dragOver = i"
        @dragleave="dragOver = null"
        @drop.prevent="onDrop(i)"
      >
        <button
          type="button"
          class="inline-flex min-h-11 min-w-11 shrink-0 items-center justify-center transition hover:scale-110 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus focus-visible:ring-offset-2"
          :title="st.is_active ? t('shuttle.active') : t('shuttle.inactive')"
          :aria-label="st.is_active ? t('shuttle.active') : t('shuttle.inactive')"
          @click="handleToggle(st)"
        >
          <CircleCheck v-if="st.is_active" class="size-5 text-fg-success-soft" aria-hidden="true" />
          <Circle v-else class="size-5 text-fg-faint" aria-hidden="true" />
        </button>

        <div v-if="editingId !== st.id" class="min-w-0 flex-1 basis-40">
          <span class="break-words text-sm font-bold text-fg-primary">{{ st.name }}</span>
          <p class="text-xs text-fg-muted">
            {{ formatCurrency(st.tube_price) }} / {{ st.per_tube }} {{ t('shuttle.perTube') }}
          </p>
        </div>
        <form
          v-else
          class="grid min-w-0 flex-1 basis-full grid-cols-2 gap-2 sm:basis-80 sm:grid-cols-[1fr_8rem_6rem]"
          @submit.prevent="saveEdit(st)"
          @keydown.esc.stop="cancelEdit"
        >
          <Input
            v-model="draft.name"
            :aria-label="t('shuttle.type')"
            class="col-span-2 sm:col-span-1"
            size="Default"
            required
            autofocus
          />
          <Input
            v-model.number="draft.tube_price"
            :aria-label="t('shuttle.tubePrice')"
            size="Default"
            type="number"
            min="0"
            step="1000"
            required
          />
          <Input
            v-model.number="draft.per_tube"
            :aria-label="t('shuttle.perTube')"
            size="Default"
            type="number"
            min="1"
            required
          />
          <div class="col-span-2 flex justify-end gap-2 sm:col-span-3">
            <IconButton
              :icon="X"
              :label="t('common.cancel')"
              size="Default"
              shape="Square"
              variant="Outline"
              @click="cancelEdit"
            />
            <IconButton
              type="submit"
              :icon="Check"
              :label="t('common.save')"
              :disabled="savingEdit"
              size="Default"
              shape="Square"
              variant="Ghost Brand"
            />
          </div>
        </form>

        <div v-if="editingId !== st.id" class="ml-auto flex items-center gap-1">
          <IconButton
            :icon="ArrowUp"
            :label="t('shuttle.moveUp')"
            :disabled="i === 0"
            :data-testid="`up-${i}`"
            size="Default"
            shape="Square"
            variant="Ghost"
            @click="move(i, i - 1)"
          />
          <IconButton
            :icon="ArrowDown"
            :label="t('shuttle.moveDown')"
            :disabled="i === types.length - 1"
            :data-testid="`down-${i}`"
            size="Default"
            shape="Square"
            variant="Ghost"
            @click="move(i, i + 1)"
          />
          <IconButton
            :icon="Pencil"
            :label="t('shuttle.editType')"
            :data-testid="`edit-${i}`"
            size="Default"
            shape="Square"
            variant="Ghost"
            @click="startEdit(st)"
          />
          <span
            :data-testid="`drag-${i}`"
            :title="t('shuttle.dragHandle')"
            class="hidden size-11 cursor-grab items-center justify-center text-fg-faint active:cursor-grabbing md:inline-flex"
            draggable="true"
            @dragstart="onDragStart(i, $event)"
            @dragend="((dragFrom = null), (dragOver = null))"
          >
            <GripVertical class="size-5" aria-hidden="true" />
          </span>
        </div>
      </div>
    </div>
  </section>
</template>
