(async () => {
  try {
    await db.init(() => sheet('<h2>كلمة مرور جديدة</h2><form class="stack" data-form="password"><input class="field" type="password" name="password" minlength="8" autocomplete="new-password" required aria-label="كلمة المرور الجديدة"><button class="btn">حفظ كلمة المرور</button></form>'));
    await start();
  } catch (e) { authScreen(); fail(e); }
})();
