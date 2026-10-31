const path = require("node:path");

const local = process.env.LOCALAPPDATA;

if (!local) {
  throw new Error("LOCALAPPDATA is not defined");
}

process.env.PLAYWRIGHT_BROWSERS_PATH =
  path.join(local, "Playwright", "browsers");

const { chromium } = require(
  path.join(
    local,
    "Playwright",
    "runtime-1.60.0",
    "node_modules",
    "playwright"
  )
);

(async () => {
  const browser = await chromium.launch({
    headless: true
  });

  try {
    console.log("Playwright:", require(
      path.join(
        local,
        "Playwright",
        "runtime-1.60.0",
        "node_modules",
        "playwright",
        "package.json"
      )
    ).version);

    console.log("Browser:", await browser.version());
    console.log("Executable:", browser.browserType().executablePath());

    const page = await browser.newPage({
      viewport: { width: 1366, height: 736 },
      deviceScaleFactor: 1
    });

    await page.setContent(
      "<html dir='rtl'><body><h1>آزمایش رندر فارسی</h1></body></html>"
    );

    await page.screenshot({
      path: path.join(process.env.TEMP, "playwright-evaluation.png"),
      fullPage: true
    });

    console.log("Screenshot completed.");
  } finally {
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exit(1);
});
