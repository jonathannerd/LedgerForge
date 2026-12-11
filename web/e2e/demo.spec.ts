import { AxeBuilder } from '@axe-core/playwright'
import { expect, test, type Page } from '@playwright/test'

const challengeBody = (page: Page) => page.locator('.exhibit-main')

test.beforeEach(async ({ page }) => { await page.emulateMedia({ reducedMotion: 'reduce' }) })

test('opens on the exhibition with two usable entry points and no application API', async ({ page }) => {
  const api: string[] = []
  const remoteFailures: string[] = []
  page.on('request', request => { if (new URL(request.url()).pathname.startsWith('/api/')) api.push(request.url()) })
  page.on('response', response => { if (response.status() >= 400) remoteFailures.push(response.url()) })
  await page.goto('./')
  await expect(page.getByRole('heading', { name: 'Think you can break the ledger?' })).toBeVisible()
  await expect(page.getByRole('link', { name: 'Challenge the Ledger', exact: true })).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Six ways to test a ledger' })).toBeVisible()
  await page.getByRole('link', { name: 'Explore the Dashboard' }).click()
  await expect(page.getByRole('heading', { name: 'Overview', exact: true })).toBeVisible()
  await expect(page.getByRole('button', { name: 'New payment' })).toHaveCount(0)
  await page.getByRole('button', { name: 'Quick tour' }).click()
  await expect(page.getByRole('heading', { name: 'Read the flow of funds' })).toBeVisible()
  await page.getByRole('button', { name: 'Next', exact: true }).click()
  await expect(page.getByRole('heading', { name: 'Investigate a risk signal' })).toBeVisible()
  await page.getByRole('button', { name: 'Skip tour' }).click()
  await page.getByRole('link', { name: 'Challenge the Ledger' }).click()
  await expect(page.getByRole('heading', { name: 'Think you can break the ledger?' })).toBeVisible()
  expect(api).toEqual([])
  expect(remoteFailures).toEqual([])
})

test('races requests against the current wallet balance and replays in a different order', async ({ page }) => {
  await page.goto('./#challenge/double-spend')
  await page.getByRole('radio', { name: 'One', exact: true }).check()
  await page.getByRole('button', { name: 'Run competing requests' }).click()
  await expect(page.getByText('1 accepted · 1 rejected')).toBeVisible()
  await expect(page.getByText('Your prediction matched. The wallet has $20.00 left.')).toBeVisible()
  await page.getByLabel('Starting balance ($)', { exact: true }).fill('240.00')
  await page.getByRole('combobox', { name: 'Competing requests' }).selectOption('3')
  await page.getByRole('combobox', { name: 'First in commit order' }).selectOption('B')
  await page.getByRole('button', { name: 'Run competing requests' }).click()
  await expect(page.getByText('3 accepted · 0 rejected')).toBeVisible()
  await expect(page.getByRole('list', { name: 'Payment outcomes' }).getByRole('listitem').first()).toContainText('Request B')
  await page.getByRole('button', { name: 'Replay the race' }).click()
  await expect(page.getByText('3 accepted · 0 rejected')).toBeVisible()
  await page.getByRole('button', { name: 'Reset experiment' }).click()
  await expect(page.getByRole('list', { name: 'Payment outcomes' })).toHaveCount(0)
  await page.getByText('Technical details and Haskell code').click()
  await expect(challengeBody(page).locator('pre')).toContainText('STM (Either e a)')
})

test('reuses one receipt and rejects a changed amount with the same key', async ({ page }) => {
  await page.goto('./#challenge/duplicate')
  await page.getByRole('button', { name: 'Send and drop the reply' }).click()
  await page.getByRole('radio', { name: 'Return the same receipt' }).check()
  await page.getByRole('button', { name: 'Retry the same payment' }).click()
  await page.getByRole('button', { name: 'Retry the same payment' }).click()
  await expect(page.getByText('Receipt #1 returned again.')).toBeVisible()
  await expect(page.getByText('1 financial posting pair')).toBeVisible()
  await page.getByLabel('Changed amount ($)', { exact: true }).fill('37')
  await page.getByRole('button', { name: 'Retry with changed amount' }).click()
  await expect(page.getByRole('status')).toContainText('That key already belongs to a different payment.')
  await expect(page.getByText('$65.00', { exact: true })).toBeVisible()
  await page.getByRole('button', { name: 'Reset experiment' }).click()
  await expect(page.getByText('$100.00', { exact: true })).toBeVisible()
})

test('preserves exact funds and shows posting legs for an accepted transfer', async ({ page }) => {
  await page.goto('./#challenge/conservation')
  await page.getByLabel('Transfer amount ($)', { exact: true }).fill('12.34')
  await page.getByRole('button', { name: 'Attempt transfer' }).click()
  await expect(page.getByRole('status')).toContainText('Transfer accepted')
  await expect(page.getByText('Debit · Ben')).toBeVisible()
  await expect(page.getByText('Credit · Ava')).toBeVisible()
  await expect(page.getByLabel('Total funds before and after')).toContainText('$200.00')
  await page.getByLabel('Transfer amount ($)', { exact: true }).fill('999')
  await page.getByRole('button', { name: 'Attempt transfer' }).click()
  await expect(page.getByRole('status')).toContainText('insufficient funds')
  await expect(page.getByText('This attempt produced no postings.')).toBeVisible()
  await page.getByRole('combobox', { name: 'To wallet' }).selectOption('ava')
  await page.getByRole('button', { name: 'Attempt transfer' }).click()
  await expect(page.getByRole('status')).toContainText('Choose two different wallets.')
  await expect(page.getByText('Pass', { exact: true })).toHaveCount(3)
})

test('lets visitors investigate before revealing a Haskell assessment', async ({ page }) => {
  await page.goto('./#challenge/follow')
  await expect(page.getByRole('heading', { name: 'Payment flows' })).toBeVisible()
  await page.getByRole('combobox', { name: 'Focus account' }).selectOption('atlas-studio')
  await page.getByRole('button', { name: /^Payment 4 / }).click()
  await expect(page.getByRole('heading', { name: 'Incoming routes before this payment' })).toBeVisible()
  await expect(page.getByText('Circular flow (+65)')).toHaveCount(0)
  await page.getByRole('radio', { name: 'Flag for review' }).check()
  await page.getByRole('button', { name: 'Reveal engine assessment' }).click()
  await expect(page.getByRole('status')).toContainText('Flag for review · 65 / 100')
  await expect(page.getByText('Circular flow (+65)')).toBeVisible()
  await page.getByRole('button', { name: 'Reset investigation' }).click()
  await page.getByRole('button', { name: 'Reveal engine assessment' }).click()
  await expect(page.getByRole('status')).toContainText('Keep monitoring · 0 / 100')
})

test('detects four kinds of journal edits and restores the authentic chain', async ({ page }) => {
  await page.goto('./#challenge/rewrite')
  await page.getByRole('button', { name: 'Verify journal copy' }).click()
  await expect(page.getByRole('status')).toContainText('Chain verified')
  await page.getByLabel('Replacement amount ($)', { exact: true }).fill('94.75')
  await page.getByRole('button', { name: 'Apply edit' }).click()
  await expect(page.getByRole('list', { name: 'Journal copy' })).toContainText('$94.75')
  await page.getByRole('button', { name: 'Verify journal copy' }).click()
  await expect(page.getByRole('status')).toContainText('Record #4 has a different SHA-256 fingerprint')
  for (const operation of ['remove', 'duplicate', 'reorder']) {
    await page.getByRole('combobox', { name: 'Journal operation' }).selectOption(operation)
    if (operation === 'remove') await page.getByRole('combobox', { name: 'Target record' }).selectOption('5')
    if (operation === 'reorder') await page.getByRole('combobox', { name: 'Target record' }).selectOption('4')
    await page.getByRole('button', { name: 'Apply edit' }).click()
    await page.getByRole('button', { name: 'Verify journal copy' }).click()
    await expect(page.getByRole('status')).toContainText(operation === 'remove' ? 'head differs from the retained checkpoint' : 'Alteration detected')
  }
  await page.getByRole('button', { name: 'Restore original' }).click()
  await page.getByRole('button', { name: 'Verify journal copy' }).click()
  await expect(page.getByRole('status')).toContainText('5 records match the retained checkpoint')
})

test('scrubs a Haskell workload and can continue into the advanced lab', async ({ page }) => {
  await page.goto('./#challenge/stress')
  await page.getByRole('button', { name: 'Next checkpoint' }).click()
  await expect(page.getByText('50 / 1,363 attempted')).toBeVisible()
  await page.getByRole('button', { name: 'Previous checkpoint' }).click()
  await expect(page.getByText('0 / 1,363 attempted')).toBeVisible()
  await page.getByRole('combobox', { name: 'Playback speed' }).selectOption('2')
  await page.getByRole('button', { name: 'Play recorded workload' }).click()
  await expect(page.getByRole('button', { name: 'Pause playback' })).toBeVisible()
  await page.getByRole('slider', { name: /Workload checkpoint/ }).focus()
  await page.keyboard.press('End')
  await expect(page.getByRole('status')).toContainText('Final journal verified by Haskell')
  await expect(page.getByText('1,200', { exact: true }).first()).toBeVisible()
  await page.getByRole('button', { name: 'Reset playback' }).click()
  await expect(page.getByText('0 / 1,363 attempted')).toBeVisible()
  await page.getByRole('link', { name: 'Simulation lab' }).click()
  await expect(page.getByRole('heading', { name: 'Simulation lab', exact: true })).toBeVisible()
  await page.getByRole('combobox', { name: 'Scenario', exact: true }).selectOption('contention')
  await page.getByRole('slider', { name: /Playback position/ }).focus()
  await page.keyboard.press('End')
  await expect(page.getByText('0 / 46', { exact: true })).toBeVisible()
  await page.getByRole('slider', { name: 'Replay sequence' }).focus()
  await page.keyboard.press('Home')
  await expect(page.getByRole('heading', { name: 'Replay at #0' })).toBeVisible()
})

test('supports mobile keyboard navigation and automated accessibility checks in both themes', async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 })
  await page.goto('./')
  const start = page.getByRole('link', { name: 'Challenge the Ledger', exact: true })
  await start.focus()
  await page.keyboard.press('Enter')
  await expect(page.getByRole('heading', { name: 'Double spending', level: 1 })).toBeVisible()
  await expect(page.getByRole('main')).toBeFocused()
  const routes = {
    welcome: 'Think you can break the ledger?',
    'challenge/double-spend': 'Double spending',
    'challenge/duplicate': 'Duplicate payment',
    'challenge/conservation': 'Conservation of money',
    'challenge/follow': 'Follow the money',
    'challenge/rewrite': 'Rewrite history',
    'challenge/stress': 'Stress test the system',
  }
  for (const theme of ['light', 'dark']) {
    if (theme === 'dark') await page.getByRole('button', { name: 'Switch to dark mode' }).click()
    await expect(page.locator('html')).toHaveAttribute('data-theme', theme)
    for (const [route, heading] of Object.entries(routes)) {
      await page.goto(`./#${route}`)
      await expect(page.getByRole('heading', { name: heading, level: 1 })).toBeVisible()
      if (route.endsWith('follow')) await expect(page.getByRole('button', { name: /^Payment 4 / })).toBeVisible()
      if (route.endsWith('rewrite')) await expect(page.getByRole('button', { name: 'Verify journal copy' })).toBeVisible()
      if (route.endsWith('stress')) await expect(page.getByRole('button', { name: 'Play recorded workload' })).toBeVisible()
      if (route.startsWith('challenge/')) {
        const summary = page.getByText('Technical details and Haskell code')
        const code = challengeBody(page).locator('pre')
        if (!await code.isVisible()) await summary.click()
        await summary.press('Tab')
        await expect(code).toBeFocused()
      }
      expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390)
      const result = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa']).analyze()
      expect(result.violations.map(issue => [issue.id, issue.nodes.map(node => node.target)]), `${theme} ${route}`).toEqual([])
    }
  }
})
