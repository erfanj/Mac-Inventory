// Temporary. node browsers.cjs <folder>
const { chromium, firefox, webkit, devices } = require('playwright');
const out = process.argv[2];
const address = 'http://localhost:8123/';
async function photograph(type, name, options, launch = {}) {
  const browser = await type.launch(launch);
  try {
    const page = await (await browser.newContext(options)).newPage();
    page.on('pageerror', (error) => console.log(name, 'error:', error.message));
    page.on('console', (message) => message.type() === 'error' && console.log(name, message.text()));
    await page.goto(address); await page.waitForTimeout(2600);
    await page.screenshot({ path: `${out}/${name}-0.png` });
    if (options.isMobile) {
      const names = await page.evaluate(() => [...document.querySelectorAll('[data-step]')].map((step) => step.dataset.step));
      for (const [index, step] of names.slice(1).entries()) {
        await page.evaluate((step) => { const top = document.querySelector('.display').offsetHeight; const b = document.querySelector(`[data-step=${step}]`).getBoundingClientRect(); scrollBy(0, b.top - top + 4); }, step);
        await page.waitForTimeout(step === 'speed' ? 2300 : 1200);
        await page.screenshot({ path: `${out}/${name}-${index + 1}.png` });
      }
    }
    return page;
  } finally {
    if (!options.keep) await browser.close();
  }
}
(async () => {
  const phone = devices['iPhone 15'];
  await photograph(webkit, 'webkit-desktop', { viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 });
  await photograph(firefox, 'firefox-desktop', { viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 });
  await Promise.all([
    photograph(webkit, 'webkit-phone', { ...phone, colorScheme: 'light' }),
    photograph(webkit, 'webkit-small', { ...devices['iPhone SE (3rd gen)'], isMobile: false, colorScheme: 'dark' }),
    photograph(webkit, 'webkit-tablet', { ...devices['iPad (gen 7)'], isMobile: false, colorScheme: 'light' }),
    photograph(chromium, 'chrome-desktop', { viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 }, { channel: 'chrome' }),
  ]);
  // Pictures for the page itself: the map without JavaScript, and the preview that other sites show next to a link.
  const browser = await chromium.launch({ channel: 'chrome' });
  for (const look of ['light', 'dark']) {
    const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2, colorScheme: look });
    await page.goto(address); await page.waitForTimeout(2600);
    await page.locator('#map').screenshot({ path: `${out}/map-${look}.png` });
  }
  const page = await browser.newPage({ viewport: { width: 1200, height: 630 }, deviceScaleFactor: 2, colorScheme: 'light' });
  await page.goto(address);
  await page.addStyleTag({ content: '.note, .download, .hero .series, .path { display: none !important } .display { grid-template-rows: 1fr } .hero { grid-template-rows: 1fr; padding-bottom: 44px } .lead { margin-bottom: 0 }' });
  await page.waitForTimeout(2600);
  await page.screenshot({ path: `${out}/preview.png` });
  await browser.close();
})();
