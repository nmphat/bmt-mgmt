<script setup lang="ts">
import { onMounted, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useAuthStore } from '@/stores/auth'
import { useAppSettingsStore } from '@/stores/appSettings'
import AppHeader from '@/components/AppHeader.vue'
import ConfirmDialog from '@/components/ConfirmDialog.vue'
import BottomNav from '@/components/BottomNav.vue'

const authStore = useAuthStore()
const appSettings = useAppSettingsStore()
const route = useRoute()
const router = useRouter()

onMounted(async () => {
  void appSettings.load()
  await authStore.initialize()
})

// Session expired or signed out in another tab while on a protected page: send to login.
watch(
  () => authStore.isAuthenticated,
  (signedIn) => {
    if (!signedIn && !authStore.loading && route.matched.some((r) => r.meta.requiresAuth)) {
      router.replace({ name: 'login', query: { redirect: route.fullPath, reason: 'auth' } })
    }
  },
)
</script>

<template>
  <div class="min-h-screen bg-surface-page">
    <AppHeader />

    <!--
      Fixed-layer contract:
      - Mobile bottom nav: z-40.
      - Sticky group payment bars: above nav with bottom offset, below sheets/modals.
      - Modal/sheet overlays and footers: above fixed bars.
      - Toasts: above non-modal fixed bars, offset on mobile so they do not cover nav/group CTAs.
    -->
    <main class="app-main-safe">
      <!-- keyed by timezone so every formatted time re-renders when the admin changes it -->
      <router-view :key="appSettings.timezone" />
    </main>

    <BottomNav />
    <ConfirmDialog />
  </div>
</template>

<style>
.app-main-safe {
  padding-bottom: calc(96px + env(safe-area-inset-bottom));
}

@media (min-width: 768px) {
  .app-main-safe {
    padding-bottom: 0;
  }
}

@media (max-width: 767px) {
  .Vue-Toastification__container.bottom-left,
  .Vue-Toastification__container.bottom-right,
  .Vue-Toastification__container.bottom-center {
    bottom: calc(148px + env(safe-area-inset-bottom));
  }
}
</style>
