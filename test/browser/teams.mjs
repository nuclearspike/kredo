// Check the public team journey on a local demo with priv/repo/seeds_loans.exs.
import assert from 'node:assert/strict'
import { createRequire } from 'node:module'

const { chromium } = createRequire(import.meta.url)('playwright')
const base = 'http://localhost:' + Number(process.argv[2] ?? 4100)
const browser = await chromium.launch({headless: true, executablePath: process.env.CHROMIUM_PATH})

try {
  for (const [width, font, locale] of [[1280, '100%', 'en'], [360, '125%', 'en'], [320, '125%', 'de']]) {
    const page = await browser.newPage({viewport: {width, height: 860}, reducedMotion: 'reduce'})
    page.setDefaultTimeout(8000)
    await page.route('**/*', route => route.request().url().startsWith(base + '/') ? route.continue() : route.abort())
    await page.addInitScript(size => {
      document.addEventListener('DOMContentLoaded', () => { document.documentElement.style.fontSize = size })
    }, font)
    await page.goto(base + '/locale/' + locale)
    await page.goto(base + '/teams')
    const link = page.locator('a[href="/teams/tejedoras-unidas-supporters"]')
    assert.equal(await link.locator('h3').innerText(), 'Tejedoras Unidas Supporters')
    await link.click()
    await page.getByRole('heading', {name: 'Tejedoras Unidas Supporters', exact: true}).waitFor()
    assert.equal(await page.locator('main h1 + .badge').innerText(), 'ES')
    const loans = await page.locator('main ul li a').evaluateAll(links => links.map(a => a.href))
    assert.equal(loans.length, 8)
    assert.equal(new Set(loans).size, 8)

    const result = await page.evaluate(async () => {
      await document.fonts.ready
      const rect = el => el.getBoundingClientRect()
      const posts = [...document.querySelectorAll('main .card-body p')]
      const buttons = [...document.querySelectorAll('main button[phx-click="translate_post"]')]
      return {
        lang: document.documentElement.lang,
        overflow: document.documentElement.scrollWidth - innerWidth,
        headingRight: rect(document.querySelector('main h1')).right,
        empty: posts.filter(p => !p.innerText.trim()).length,
        translations: buttons.length,
        gap: Math.min(...buttons.map(b => rect(b).top - rect(b.closest('.card-body').querySelector('p')).bottom))
      }
    })
    assert.equal(result.lang, locale)
    assert.equal(result.overflow, 0)
    assert.ok(result.headingRight <= width)
    assert.equal(result.empty, 0)
    assert.ok(result.translations > 0 && result.gap >= 8)
    console.log('Team profile passed', width, font, locale)
    await page.close()
  }
} finally {
  await browser.close()
}
