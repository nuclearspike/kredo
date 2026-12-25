import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { controlSpacingErrors, measureControlSpacing } from './helpers/ui-spacing.mjs'

const { chromium } = createRequire(import.meta.url)('playwright')
const browser = await chromium.launch({headless: true, executablePath: process.env.CHROMIUM_PATH})
const base = 'http://localhost:' + process.argv[2]
const groups = new Map()
const errors = []
async function connected(page) {
  await page.locator('[data-phx-main].phx-connected').waitFor({state: 'attached'})
  await page.locator('.phx-click-loading, .phx-change-loading, .phx-submit-loading').first().waitFor({state: 'detached'})
}

async function journey(variant, width, font) {
  const context = await browser.newContext({viewport: {width, height: 860}, reducedMotion: 'reduce'})
  context.setDefaultTimeout(8000)
  await context.route('**/*', route => route.request().url().startsWith(base + '/') ? route.continue() : route.abort())
  await context.addInitScript(size => {
    document.addEventListener('DOMContentLoaded', () => { document.documentElement.style.fontSize = size })
  }, font)

  const page = await context.newPage()
  page.on('pageerror', error => errors.push(error.message))
  const loc = s => page.locator(s)
  const click = async s => { await loc(s).click(); await connected(page) }
  await page.goto(base + '/login')
  await loc('#demo-partner').click()
  await page.waitForURL(base + '/partner')
  await connected(page)
  const sample = async (name, selector, expected) => {
    await connected(page)
    await page.evaluate(() => document.fonts.ready)
    const actions = loc(selector)
    const ids = await actions.evaluateAll(nodes => nodes.map(n => n.id))
    assert.deepEqual(ids, expected, name)
    const rows = await actions.evaluateAll(measureControlSpacing)
    // The amount and date can sit outside the flex or grid that owns a group.
    const outside = await actions.evaluateAll(nodes => nodes.map(n => {
      const group = n.parentElement
      if (!group.classList.contains('review-actions')) return []
      return [...group.parentElement.children]
        .filter(el => el !== group && el.offsetWidth && el.offsetHeight)
        .map(el => {
          const {left, right, top, bottom} = el.getBoundingClientRect()
          return {left, right, top, bottom}
        })
    }))
    rows.forEach((row, i) => {
      row.neighbors.push(...outside[i])
      assert.ok(row.box.left >= -0.5 && row.box.right <= width + 0.5, name + ' overflow')
    })
    const heights = rows.map(r => r.box.bottom - r.box.top)
    if (Math.max(...heights) - Math.min(...heights) > 1) errors.push(name + ' unequal heights')
    const group = groups.get(name) || {name, stretch: true}
    group[variant] = rows
    groups.set(name, group)
    errors.push(...controlSpacingErrors(rows, group).map(error => variant + ' / ' + name + ' / ' + error))
  }
  const filters = ['collections-today', 'collections-overdue', 'collections-future']
  await sample('Workspace totals', '#partner-collections a', filters)
  await click('#collections-today')
  await loc('#repayments-search-q').waitFor()
  await sample('Payment totals', '#partner-collections a', filters)
  assert.match(await loc('#collections-today').innerText(), /Heute fällig/)
  const input = loc('#repayments-search-q')
  const search = await input.evaluate(el => {
    const label = el.labels[0].querySelector('.label').getBoundingClientRect()
    const box = el.getBoundingClientRect()
    const style = getComputedStyle(el)
    return {height: box.height, gap: box.top - label.bottom,
      padding: [style.paddingLeft, style.paddingRight, style.paddingTop, style.paddingBottom].map(parseFloat),
      font: parseFloat(style.fontSize)}
  })
  assert.ok(search.height >= 43.5 && search.gap >= 5.5 && Math.max(...search.padding) <= search.font, JSON.stringify(search))
  await click('#collections-future')
  assert.equal(await loc('#repayment-list button').count(), 0)
  await click('#collections-overdue')
  await loc('#repayment-list .text-error').first().waitFor()
  await click('#collections-today')
  await sample('Page receipts', '#page-receipts button', ['add-page'])
  await sample('Next page', '#repayment-pages .action', ['next-payments'])
  await click('#next-payments')
  await sample('Page controls', '#repayment-pages .action', ['previous-payments', 'next-payments'])
  await click('#previous-payments')
  const item = i => loc('#repayment-list li').nth(i).getAttribute('data-item')
  const first = await item(0)
  const second = await item(1)
  const third = await item(2)
  const firstActions = '#repayment-list li:first-child button'
  await sample('Single receipt', firstActions, ['receipt-' + first, 'record-' + first])
  assert.equal(await loc('#preview-receipts').isDisabled(), true)
  await click('#add-page')
  await sample('Page selected', '#receipt-actions button', ['clear-receipts', 'preview-receipts'])
  assert.match(await loc('#selection-total').innerText(), /25/)
  await click('#next-payments')
  const next = await item(0)
  await click('#receipt-' + next)
  await click('#preview-receipts')
  await sample('Preview pages', '#repayment-pages .action', ['next-payments'])
  await click('#next-payments')
  assert.equal(await item(0), next)
  await click('#previous-payments')
  await click('#cancel-receipts')
  await loc('#preview-receipts:focus').waitFor()
  assert.equal(await item(0), next)
  await click('#previous-payments')
  await click('#clear-receipts')
  await click('#receipt-' + first)
  await loc('#receipt-' + first + '[aria-pressed=true]').waitFor()
  await sample('Selected receipt', firstActions, ['receipt-' + first])
  await click('#receipt-' + first)
  await loc('#record-' + first).waitFor()
  await input.fill('taller')
  await page.waitForURL(url => url.searchParams.get('q') === 'taller')
  await click('#receipt-' + first)
  await click('#receipt-' + second)
  await click('#preview-receipts')
  await loc('#payment-preview:focus').waitFor()
  await sample('Confirm or cancel', '#confirm-actions button', ['cancel-receipts', 'confirm-receipts'])
  assert.equal(await loc('#repayment-list li').count(), 2)
  await click('#cancel-receipts')
  await loc('#preview-receipts:focus').waitFor()
  assert.equal(await input.inputValue(), 'taller')
  assert.equal(await loc('#repayment-list button[aria-pressed=true]').count(), 2)
  await click('#preview-receipts')

  const tab = await context.newPage()
  await tab.goto(base + '/partner/repayments?period=today')
  await connected(tab)
  await tab.locator('#record-' + first).click()
  await tab.locator('#record-' + first).waitFor({state: 'detached'})
  await click('#confirm-receipts')
  await loc('#failed-' + first).waitFor()
  await sample('Failed receipt', '#failed-payments button', ['discard-' + first])
  assert.match(await loc('#collection-result[role=status]').innerText(), /Erfasste Zahlungen · 1/)
  assert.equal(await loc('#repayment-list [data-item="' + second + '"]').count(), 0)
  await click('#preview-receipts')
  assert.equal(await loc('#confirm-receipts').count(), 0)
  await click('#discard-' + first)
  await loc('#record-' + third).waitFor()
  await click('#receipt-' + third)
  await click('#preview-receipts')
  await click('#confirm-receipts')
  await loc('#repayments-search-q').waitFor()
  assert.equal(await loc('#receipt-issues').count(), 0)
  await loc('#workspace-link').evaluate(link => link.scrollIntoView({block: 'center'}))
  if (variant === 'compactLarge') {
    const menu = loc('#mobile-navigation nav')
    assert.equal(await menu.isVisible(), false)
    await click('#mobile-navigation button')
    await menu.waitFor({state: 'visible'})
    await input.focus()
    await menu.waitFor({state: 'hidden'})
    await loc('#workspace-link').evaluate(link => link.scrollIntoView({block: 'center'}))
  }
  await click('#workspace-link')
  await loc('#partner-applications').waitFor({state: 'attached'})
  await click('#collections-today')
  await loc('#repayments-search-q').waitFor()
  assert.equal(await loc('[data-item="' + third + '"]').count(), 0)
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
  await context.close()
}

try {
  await journey('normal', 1160, '100%')
  await journey('compactLarge', 320, '125%')
  const measurements = [...groups.values()]
  assert.ok(measurements.every(g => g.normal && g.compactLarge))
  if (process.env.BUILD_OUTPUT_DIR) {
    writeFileSync(join(process.env.BUILD_OUTPUT_DIR, 'measurements.json'), JSON.stringify(measurements))
  }
  assert.deepEqual(errors, [])
  console.log('Repayments passed at both widths across ' + groups.size + ' control groups.')
} finally {
  await browser.close()
}
