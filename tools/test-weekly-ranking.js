const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const bundledPage = path.join(__dirname, '..', '商城后台联动测试版.html');
const page = fs.readFileSync(fs.existsSync(bundledPage) ? bundledPage : path.join(__dirname, 'plugin-integration', '商城后台联动测试版.html'), 'utf8');
for (const script of page.matchAll(/<script[^>]*>([\s\S]*?)<\/script>/g)) new vm.Script(script[1]);

const parser = page.slice(page.indexOf('function parseCsv('), page.indexOf('document.getElementById("rankCaption")'));
const ranking = page.slice(page.indexOf('function parseMemberRanking('), page.indexOf("document.getElementById('rankWeek').onchange"));
const input = {};
let published;
const context = {
  data: {rankWeek: '2026-11-23', business: [], catalog: {}},
  document: {getElementById: () => input},
  localStorage: {setItem: () => {}},
  key: 'test-only',
  allowedThemes: ['green'],
  welcomeDefaults: {},
  rewardDefaults: {reward1: 500, reward2: 300, reward3: 200, rewardOther: 100},
  atob, btoa, TextDecoder, TextEncoder,
  renderRank: () => {},
  render: () => {},
  download: html => { published = html; },
  say: text => { context.notice = text; }
};
vm.createContext(context);
vm.runInContext(parser + ranking, context);
const exportStart = page.indexOf('document.getElementById("export").onclick=');
vm.runInContext(page.slice(exportStart, page.indexOf('</script>', exportStart)), context);
const exportPage = input.onclick;

const legacyCSV = [
  '客户名称,识别码(wxid),标签,积分,累计米数,排名',
  '"王小明","member1","",800,10000,1',
  '--- 流水明细 ---',
  '时间,客户名称,识别码(wxid),积分变化,米数变化,说明',
  '2026-11-23 00:00:00,"王小明","member1",500,500,"进货"',
  '2026-11-25 08:00:00,"王小明","member1",100,0,"奖励"',
  '2026-11-29 23:59:59,"王小明","member1",-100,-100,"退货, 已确认"',
  '2026-11-30 00:00:00,"王小明","member1",900,900,"下周"',
  '2026-11-24 08:00:00,"李明","member2",300,300,"进货"'
].join('\r\n');

async function importFile(csv) {
  const target = {files: [{text: async () => csv}], value: 'upload'};
  await input.onchange({target});
  assert.equal(target.value, '');
}

async function verify() {
  await importFile(legacyCSV);
  assert.match(context.notice, /补填缺少的省份/);
  const legacy = JSON.parse(JSON.stringify(context.data.ranking));
  assert.deepEqual(legacy.map(row => [row.masked, row.meters]), [['王**', 400], ['李*', 300]]);
  const json = JSON.stringify(legacy);
  assert.doesNotMatch(json, /member1|王小明|李明/);
  assert.equal(context.data.rankingCalculatedWeek, '2026-11-23');

  await importFile('\uFEFF周一,姓名,米数\r\n2026-11-30,李*,350\r\n2026-11-30,王**,510\r\n');
  assert.equal(context.data.rankWeek, '2026-11-30');
  assert.deepEqual(JSON.parse(JSON.stringify(context.data.ranking)).map(row => [row.masked, row.meters]),
    [['王**', 510], ['李*', 350]]);
  const accepted = context.data.ranking;

  for (const invalid of [
    '周一,姓名,米数\n2026-11-30,王小明,510',
    '周一,姓名,米数\n2026-11-30,王**,510\n2026-12-07,李*,350',
    '周一,姓名,米数\n2026-11-29,王**,510',
    '周一,姓名,米数\n2026-11-30,王**,-1'
  ]) {
    await importFile(invalid);
    assert.match(context.notice, /生成周榜失败/);
    assert.equal(context.data.ranking, accepted);
  }
  await exportPage();
  assert.match(context.notice, /填写省份/);
  assert.equal(published, undefined);
  await importFile('\uFEFF周一,姓名,米数,省份\r\n2026-11-30,李*,350,浙江\r\n2026-11-30,王**,510,广东\r\n');
  assert.match(context.notice, /已自动带入省份/);
  assert.deepEqual(JSON.parse(JSON.stringify(context.data.ranking)).map(row => row.province), ['广东', '浙江']);
  context.data.rankWeek = '2026-12-07';
  await exportPage();
  assert.match(context.notice, /周次已改变/);
  assert.equal(published, undefined);
  context.data.rankWeek = '2026-11-30';
  await exportPage();
  assert.match(context.notice, /已生成/);
  assert.match(published, /王\*\*<\/strong><small>广东/);
  assert.match(published, /2026\.11\.30 — 2026\.12\.06/);
  assert.match(published, /data-music-src="https:\/\/music-assets\./);
  assert.doesNotMatch(published, /member1|王小明|李明/);
  console.log('通过：兼容新旧 CSV、跨周边界、退货净米数、奖励积分隔离、脱敏、异常保护和生成客户页');
}

verify().catch(error => { console.error(error); process.exitCode = 1; });
