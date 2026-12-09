import { computed, ref } from 'vue'
import { defineStore } from 'pinia'
import { supabase } from '@/lib/supabase'
import { DEFAULT_BANK_TEMPLATE, type BankConfig, type BankConfigInput } from '@/types'

const normalizeBankConfig = (config: BankConfig): BankConfig => ({
  id: config.id,
  bank_id: config.bank_id.trim().toUpperCase(),
  account_number: config.account_number.trim(),
  account_name: config.account_name.trim(),
  template: (config.template || DEFAULT_BANK_TEMPLATE).trim(),
  is_active: Boolean(config.is_active),
})

export const useBankConfigStore = defineStore('bankConfig', () => {
  const configs = ref<BankConfig[]>([])
  const loading = ref(false)
  const loaded = ref(false)
  const error = ref<string | null>(null)

  // null = nothing configured yet; callers must show a clear message instead of a made-up account.
  const activeBank = computed<BankConfig | null>(
    () => configs.value.find((config) => config.is_active) ?? configs.value[0] ?? null,
  )

  async function fetchConfigs(force = false) {
    if (loaded.value && !force) return configs.value
    if (loading.value) return configs.value

    loading.value = true
    error.value = null

    try {
      const { data, error: fetchError } = await supabase.rpc('list_bank_configs')
      if (fetchError) throw fetchError

      configs.value = ((data as BankConfig[] | null) ?? []).map(normalizeBankConfig)
      loaded.value = true
      return configs.value
    } catch (fetchError) {
      error.value = fetchError instanceof Error ? fetchError.message : 'Unable to load bank config'
      throw fetchError
    } finally {
      loading.value = false
    }
  }

  async function createConfig(config: BankConfigInput) {
    const bank_id = config.bank_id.trim().toUpperCase()
    const account_number = config.account_number.trim()
    const account_name = config.account_name.trim()

    if (!bank_id || !account_number || !account_name) {
      throw new Error('Bank ID, account number, and account name are required')
    }

    // One atomic call: the RPC deactivates the others when this one becomes active.
    const { error: rpcError } = await supabase.rpc('add_bank_config', {
      p_bank_id: bank_id,
      p_account_number: account_number,
      p_account_name: account_name,
      p_template: (config.template || DEFAULT_BANK_TEMPLATE).trim(),
      p_make_active: Boolean(config.is_active),
    })
    if (rpcError) throw rpcError
    return fetchConfigs(true)
  }

  async function setDefault(id: string) {
    const { error: rpcError } = await supabase.rpc('set_active_bank_config', { p_id: id })
    if (rpcError) throw rpcError
    return fetchConfigs(true)
  }

  async function deleteConfig(config: BankConfig) {
    if (configs.value.length <= 1) {
      throw new Error('At least one bank config is required')
    }
    // The RPC promotes another account when the active one is deleted.
    const { error: rpcError } = await supabase.rpc('delete_bank_config', { p_id: config.id })
    if (rpcError) throw rpcError
    return fetchConfigs(true)
  }

  return {
    configs,
    loading,
    loaded,
    error,
    activeBank,
    fetchConfigs,
    createConfig,
    setDefault,
    deleteConfig,
  }
})
