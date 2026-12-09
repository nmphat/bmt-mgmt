<script setup lang="ts">
import PageContainer from '@/components/ui/PageContainer.vue'
import { ref, computed, onMounted } from 'vue'
import { useRouter } from 'vue-router'
import { useAuthStore } from '@/stores/auth'
import { useLangStore } from '@/stores/lang'
import { supabase } from '@/lib/supabase'
import { formatCurrency } from '@/utils/formatters'
import { LogOut, LogIn, User, ChevronRight, Loader2 } from 'lucide-vue-next'
import Avatar from '@/components/ui/Avatar.vue'
import Button from '@/components/ui/Button.vue'
import EmptyState from '@/components/ui/EmptyState.vue'
import RoleBadge from '@/components/ui/RoleBadge.vue'
import SectionHeader from '@/components/ui/SectionHeader.vue'
import Skeleton from '@/components/ui/Skeleton.vue'
import SkeletonRegion from '@/components/skeletons/SkeletonRegion.vue'
import { useDelayedFlag } from '@/composables/useDelayedFlag'

const authStore = useAuthStore()
const langStore = useLangStore()
const router = useRouter()
const t = computed(() => langStore.t)

// ── Debt overview ──────────────────────────────────────────
const myDebt = ref(0)
const unpaidCount = ref(0)
const debtLoading = ref(false)
const showDebtSkeleton = useDelayedFlag(debtLoading)

async function fetchDebt() {
  if (!authStore.profile?.id) return
  debtLoading.value = true
  try {
    const { data } = await supabase.rpc('get_member_debt', { p_member_id: authStore.profile.id })
    const row = (data as { total_debt: number; unpaid_session_count: number }[] | null)?.[0]
    if (row) {
      myDebt.value = Number(row.total_debt) || 0
      unpaidCount.value = Number(row.unpaid_session_count) || 0
    }
  } finally {
    debtLoading.value = false
  }
}

onMounted(() => {
  if (authStore.isAuthenticated) fetchDebt()
})

// ── Logout ─────────────────────────────────────────────────
const loggingOut = ref(false)
async function handleLogout() {
  loggingOut.value = true
  await authStore.signOut()
  router.push('/login')
}

const displayName = computed(
  () => authStore.profile?.display_name || authStore.user?.email || t.value('common.user'),
)
const avatarChar = computed(() => displayName.value.charAt(0).toUpperCase())
const isAdmin = computed(() => authStore.isAdmin)
</script>

<template>
  <PageContainer width="Narrow">
    <div class="space-y-5">
      <!-- ── Guest state ─────────────────────────────────── -->
      <template v-if="!authStore.isAuthenticated">
        <EmptyState :icon="User">
          {{ t('profile.guestPrompt') }}
          <template #action>
            <Button
              as="RouterLink"
              to="/login"
              size="Large"
              variant="Primary"
              :leading-icon="LogIn"
            >
              {{ t('auth.login') }}
            </Button>
          </template>
        </EmptyState>
      </template>

      <template v-else>
        <!-- ── User card ──────────────────────────────────── -->
        <div
          class="flex items-center gap-4 rounded-xl border border-line-divider bg-surface-card p-6 shadow-sm"
        >
          <Avatar size="64" :initial="avatarChar" />
          <div class="flex min-w-0 flex-1 flex-col gap-1">
            <h2 class="truncate text-xl font-bold text-fg-primary">{{ displayName }}</h2>
            <p class="truncate text-sm text-fg-muted">{{ authStore.user?.email }}</p>
            <RoleBadge :role="isAdmin ? 'Admin' : 'Member'" size="Small" class="self-start" />
          </div>
        </div>

        <!-- ── Debt overview ──────────────────────────────── -->
        <div
          class="overflow-hidden rounded-xl border border-line-divider bg-surface-card shadow-sm"
        >
          <SectionHeader :title="t('profile.myDebt')" :level="3" />
          <div class="p-5">
            <SkeletonRegion v-if="debtLoading">
              <div v-if="showDebtSkeleton" class="flex items-center justify-between gap-4">
                <div class="flex flex-1 flex-col gap-2">
                  <Skeleton class="h-7 w-40" />
                  <Skeleton class="h-3 w-24" />
                </div>
                <Skeleton shape="Block" class="h-11 w-28" />
              </div>
            </SkeletonRegion>
            <div v-else class="flex items-center justify-between">
              <div>
                <div
                  class="text-xl font-bold"
                  :class="myDebt > 0 ? 'text-fg-danger' : 'text-fg-success'"
                >
                  {{ myDebt > 0 ? formatCurrency(myDebt) : t('profile.debtFree') }}
                </div>
                <div v-if="myDebt > 0" class="text-sm text-fg-muted mt-0.5">
                  {{ t('profile.unpaidSessions', { count: unpaidCount }) }}
                </div>
              </div>
              <Button
                v-if="authStore.profile?.id"
                as="RouterLink"
                :to="'/member/' + authStore.profile.id"
                size="Small"
                variant="Ghost"
                :trailing-icon="ChevronRight"
              >
                {{ t('profile.viewHistory') }}
              </Button>
            </div>
          </div>
        </div>

        <!-- ── Logout ──────────────────────────────────────── -->
        <div
          class="overflow-hidden rounded-xl border border-line-divider bg-surface-card shadow-sm"
        >
          <button
            @click="handleLogout"
            :disabled="loggingOut"
            class="flex w-full items-center justify-between px-5 py-4 text-status-danger-action transition hover:bg-status-danger-subtle focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-line-focus disabled:cursor-not-allowed disabled:opacity-50"
          >
            <div class="flex items-center gap-3">
              <LogOut class="size-5" />
              <span class="font-medium">{{ t('auth.logout') }}</span>
            </div>
            <Loader2 v-if="loggingOut" class="size-4 animate-spin" />
          </button>
        </div>

        <!-- Bottom spacer for BottomNav on mobile -->
        <div class="h-2" />
      </template>
    </div>
  </PageContainer>
</template>
