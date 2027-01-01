import assert from 'node:assert/strict';

// Exercise real pointer capture, including a touch sequence in Chromium.
export async function drag(page, control, distance, vertical = 0) {
  await control.scrollIntoViewIfNeeded();
  const box = await control.boundingBox();
  const x = box.x + box.width / 2, y = box.y + box.height / 2;
  const context = page.context();
  if (context.browser().browserType().name() === 'chromium') {
    const session = await context.newCDPSession(page);
    const touch = (type, step) => session.send('Input.dispatchTouchEvent', {
      type, touchPoints: step == null ? [] : [{ x: x + distance * step, y: y + vertical * step }],
    });
    try {
      await touch('touchStart', 0);
      for (let i = 1; i <= 8; i++) await touch('touchMove', i / 8);
      await touch('touchEnd');
    } finally { await session.detach(); }
  } else {
    await page.mouse.move(x, y);
    await page.mouse.down();
    await page.mouse.move(x + distance, y + vertical, { steps: 8 });
    await page.mouse.up();
  }
}

export async function slide(page, verb, fraction = 1, vertical = 0) {
  const thumb = page.getByRole('button', { name: `Slide to ${verb}`, exact: true });
  await thumb.waitFor();
  const travel = await thumb.evaluate(node => node.parentElement.getBoundingClientRect().width);
  assert.ok(travel > 100, 'The confirm gesture needs room for deliberate travel');
  await drag(page, thumb, travel * fraction, vertical);
}
