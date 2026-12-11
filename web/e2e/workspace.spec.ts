import { AxeBuilder } from '@axe-core/playwright'
import { expect, test } from '@playwright/test'

test('posts, retries, reverses, schedules, and verifies payments against PostgreSQL', async ({ page, request }) => {
  const key = crypto.randomUUID().slice(0, 8)
  const account = `test-${key}`
  const payment = `pay-${key}`
  const opened = await page.goto('/#accounts')
  expect(opened?.ok()).toBeTruthy()
  await page.getByRole('button', { name: 'Open account' }).click()
  await page.getByLabel('Account ID').fill(account)
  await page.getByRole('button', { name: 'Create account' }).click()
  await expect(page.getByText(account, { exact: true })).toBeVisible()

  await page.getByRole('link', { name: 'Transactions', exact: true }).click()
  await expect(page.getByText('Live connection', { exact: true })).toBeVisible()
  await page.getByRole('button', { name: 'New payment' }).click()
  await page.getByLabel('From account').selectOption('treasury')
  await page.getByLabel('To account').selectOption(account)
  await page.getByLabel('Amount (USD)').fill('17.35')
  await page.getByLabel('Idempotency key').fill(payment)
  await page.getByRole('button', { name: 'Post payment' }).click()
  await expect(page.getByRole('dialog')).toContainText('$17.35')
  await expect(page.getByRole('dialog')).toContainText(payment)

  const retry = await request.post('/api/transactions', { data: {
    idempotencyKey: payment, from: 'treasury', to: account, dollars: '17.35',
  } })
  expect(retry.ok()).toBeTruthy()
  const receipt = await retry.json()
  const conflict = await request.post('/api/transactions', { data: {
    idempotencyKey: payment, from: 'treasury', to: account, dollars: '17.36',
  } })
  expect(conflict.status()).toBe(409)
  await page.getByRole('button', { name: 'Reverse payment' }).click()
  await page.getByRole('button', { name: 'Confirm reversal' }).click()
  await expect(page.getByRole('dialog')).toContainText('Reverses')
  await page.getByRole('button', { name: 'Close dialog' }).click()

  const future = new Date(Date.now() + 3_000).toISOString()
  const scheduled = await request.post('/api/schedules', { data: {
    payment: { idempotencyKey: `scheduled-${key}`, from: 'treasury', to: account, dollars: '6.20' }, executeAt: future,
  } })
  expect(scheduled.ok()).toBeTruthy()
  await page.getByRole('button', { name: 'Scheduled', exact: true }).click()
  await expect(page.getByRole('row', { name: new RegExp(`scheduled-${key}`) })).toContainText('Paid', { timeout: 15_000 })

  await page.getByRole('button', { name: 'Payment history' }).click()
  await page.getByRole('textbox', { name: 'Search transactions' }).fill(payment)
  await page.getByRole('button', { name: 'Search', exact: true }).click()
  await expect(page.getByText(payment, { exact: true })).toHaveCount(1)
  await page.getByRole('link', { name: 'Event journal' }).click()
  await expect(page.getByRole('heading', { name: 'Integrity verified' })).toBeVisible()
  const replay = await request.get(`/api/journal/${receipt.sequenceId}/replay`)
  expect((await replay.json()).replayAccounts).toContainEqual({ account, balanceMinor: '1735' })
})

test('runs a concurrent synthetic workload and exposes evaluation, telemetry, and replay', async ({ page, request }) => {
  await page.goto('/#lab')
  await page.getByLabel('Target attempts / sec').fill('0')
  const accepted = page.waitForResponse(res => res.url().endsWith('/api/lab') && res.request().method() === 'POST')
  await page.getByRole('button', { name: 'Run simulation' }).click()
  const result = await accepted
  expect(result.ok()).toBeTruthy()
  const started = await result.json() as { acceptedRun: number }
  await expect(page.getByText(new RegExp(`Run #${started.acceptedRun} ·`))).toBeVisible()
  await expect(page.getByText('Final journal verified')).toBeVisible({ timeout: 30_000 })
  await expect(page.getByRole('heading', { name: 'Workload comparison' })).toBeVisible()
  const response = await request.get('/api/lab')
  const report = await response.json()
  expect(report.current).toMatchObject({ phase: 'complete', posted: 1200, duplicates: 100, rejected: 63, verification: 'verified' })
  expect(report.current.throughput).toBeGreaterThan(0)
  expect(report.current.metrics.truePositive).toBeGreaterThan(0)
  await page.getByRole('button', { name: 'Verify run' }).click()
  await expect(page.getByText(/Journal and accounting checks passed/)).toBeVisible()
  await page.getByRole('slider', { name: 'Simulation replay' }).focus()
  await page.keyboard.press('Home')
  await expect(page.getByRole('heading', { name: 'Replay at #0', exact: true })).toBeVisible()
})

test('navigates on mobile and persists the selected color mode', async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 })
  await page.goto('/')
  await expect(page.getByRole('heading', { name: 'Overview' })).toBeVisible()
  const menu = page.getByRole('button', { name: 'Toggle navigation' })
  await menu.click()
  await expect(page.getByRole('link', { name: 'Overview', exact: true })).toBeFocused()
  await page.keyboard.press('Escape')
  await expect(menu).toBeFocused()
  await expect(menu).toHaveAttribute('aria-expanded', 'false')
  await menu.click()
  await page.getByRole('button', { name: 'Dark mode' }).click()
  await page.getByRole('link', { name: 'Network' }).click()
  await expect(page.getByRole('heading', { name: 'Payment flows' })).toBeVisible()
  await page.getByLabel('Focus account').selectOption('treasury')
  await expect(page.locator('.graph-inspector').getByText('Treasury', { exact: true }).first()).toBeVisible()
  await page.reload()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
  await expect(page.getByRole('heading', { name: 'Payment flows' })).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390)
})

test('checks the workspace for automated accessibility violations in both themes', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await page.goto('/')
  const routes = [
    ['overview', 'Recent payments'], ['transactions', 'Transactions'], ['accounts', 'Customer wallets'],
    ['network', 'Payment flows'], ['fraud', 'Risk activity'], ['journal', 'Integrity verified'],
    ['assurance', 'Money conservation'], ['lab', 'Run telemetry'],
  ]
  for (const theme of ['light', 'dark']) {
    if (theme === 'dark') await page.getByRole('button', { name: 'Dark mode' }).click()
    await expect(page.locator('html')).toHaveAttribute('data-theme', theme)
    for (const [route, heading] of routes) {
      await page.goto(`/#${route}`)
      await expect(page.getByRole('heading', { name: heading, exact: true })).toBeVisible()
      const result = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa']).analyze()
      expect(result.violations.map(violation => ({ rule: violation.id, nodes: violation.nodes.map(node => node.target) })),
        `${theme} mode, ${route}`).toEqual([])
    }
  }
})

test('renders evidence for a fraud case and verifies an isolated journal copy', async ({ page }) => {
  await page.goto('/#fraud')
  await expect(page.getByRole('heading', { name: 'Threshold sensitivity' })).toBeVisible()
  await page.getByRole('button', { name: 'Inspect lf-30-e' }).click()
  await page.getByRole('button', { name: 'Trace related payments' }).click()
  await expect(page.getByText('Concentration (HHI)')).toBeVisible()
  await page.getByRole('button', { name: 'Close dialog' }).click()
  await page.getByRole('link', { name: 'Ledger verification' }).click()
  await expect(page.getByRole('heading', { name: 'PostgreSQL projections' })).toBeVisible()
  await page.getByRole('button', { name: 'Verify copy' }).click()
  await expect(page.getByText('Alteration detected')).toBeVisible()
  await page.getByLabel('Journal operation').selectOption('clean')
  await page.getByRole('button', { name: 'Verify copy' }).click()
  await expect(page.getByText('Chain accepted')).toBeVisible()
})
