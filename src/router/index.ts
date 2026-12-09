import { createRouter, createWebHistory } from 'vue-router'
import { useAuthStore } from '@/stores/auth'

const router = createRouter({
  history: createWebHistory(import.meta.env.BASE_URL),
  routes: [
    {
      path: '/',
      name: 'home',
      component: () => import('../views/HomePage.vue'),
    },
    {
      path: '/sessions',
      name: 'dashboard',
      component: () => import('../views/DashboardView.vue'),
    },
    {
      path: '/member/:id',
      name: 'member-detail',
      component: () => import('../views/MemberDetailView.vue'),
    },
    {
      path: '/login',
      name: 'login',
      component: () => import('../views/LoginView.vue'),
    },
    {
      path: '/session/:id',
      name: 'session-detail',
      component: () => import('../views/SessionDetailView.vue'),
    },
    {
      path: '/create-session',
      name: 'create-session',
      component: () => import('../views/CreateSessionView.vue'),
      meta: { requiresAuth: true, requiresAdmin: true },
    },
    {
      path: '/settings',
      name: 'settings',
      component: () => import('../views/SettingsView.vue'),
      meta: { requiresAuth: true, requiresAdmin: true },
    },
    {
      path: '/unmatched-payments',
      name: 'unmatched-payments',
      component: () => import('../views/UnmatchedPaymentsView.vue'),
      meta: { requiresAuth: true, requiresAdmin: true },
    },
    {
      path: '/members',
      name: 'members',
      component: () => import('../views/MemberView.vue'),
    },
    {
      path: '/pay',
      name: 'payment',
      component: () => import('../views/PaymentView.vue'),
    },
    {
      path: '/profile',
      name: 'profile',
      component: () => import('../views/ProfileView.vue'),
    },
    {
      path: '/:pathMatch(.*)*',
      name: 'not-found',
      component: () => import('../views/NotFoundView.vue'),
    },
  ],
})

router.beforeEach(async (to, from, next) => {
  const authStore = useAuthStore()

  const requiresAuth = to.matched.some((record) => record.meta.requiresAuth)
  const requiresAdmin = to.matched.some((record) => record.meta.requiresAdmin)

  // A public page has no decision to make from the session, so do not hold the first render (and its
  // data requests) behind getSession + get_my_profile. The session still loads in the background and the
  // page reacts to it (admin buttons appear when it arrives).
  if (!requiresAuth && to.name !== 'login') {
    void authStore.initialize()
    next()
    return
  }

  // initialize() is idempotent and returns the shared in-flight promise, so this waits for the
  // session whether App.vue or this guard started it.
  await authStore.initialize()

  // A signed-in user has nothing to do on /login.
  if (to.name === 'login' && authStore.isAuthenticated) {
    const redirect = to.query.redirect
    next(typeof redirect === 'string' && redirect.startsWith('/') ? redirect : '/')
    return
  }

  if (requiresAuth && !authStore.isAuthenticated) {
    next({
      name: 'login',
      query: {
        redirect: to.fullPath,
        reason: requiresAdmin ? 'admin' : 'auth',
      },
    })
    return
  }

  if (requiresAdmin && !authStore.isAdmin) {
    // Non-admins go home with a reason the page can show.
    next({ name: 'home', query: { reason: 'forbidden' } })
    return
  }

  next()
})

export default router
