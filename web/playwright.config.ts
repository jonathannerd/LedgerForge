import { defineConfig } from '@playwright/test'

export default defineConfig({
  testDir: './e2e',
  testMatch: process.env.LEDGERFORGE_E2E_DEMO === '1' ? 'demo.spec.ts' : 'workspace.spec.ts',
  workers: 1,
  timeout: 45_000,
  use: {
    baseURL: process.env.LEDGERFORGE_E2E_URL ?? 'http://127.0.0.1:4173',
    channel: process.env.LEDGERFORGE_BROWSER === 'chrome' ? 'chrome' : undefined,
    trace: 'retain-on-failure',
  },
})
