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

  await verifyTier1To4AndH2();
}

function resetRankingState({
  rankWeek = '2026-11-23',
  rankRewardMode = 'csv',
  rankCaption = '榜单数据及奖励以商家公布为准',
  reward1 = 500,
  reward2 = 300,
  reward3 = 200,
  rewardOther = 100
} = {}) {
  published = undefined;
  context.notice = '';
  context.data.ranking = null;
  context.data.rankingCalculatedWeek = '';
  context.data.rankWeek = rankWeek;
  context.data.rankRewardMode = rankRewardMode;
  context.data.rankCaption = rankCaption;
  context.data.reward1 = reward1;
  context.data.reward2 = reward2;
  context.data.reward3 = reward3;
  context.data.rewardOther = rewardOther;
}

function csvField(value) {
  const text = String(value ?? '');
  return /[",\r\n]/.test(text) ? '"' + text.replace(/"/g, '""') + '"' : text;
}

function buildFullCSV(summaryRows, detailRows, eol = '\r\n') {
  const lines = [
    '客户名称,识别码(wxid),标签,积分,累计米数,排名,会员等级,兑换次数',
    ...summaryRows.map(r => [
      csvField(r.name), csvField(r.wxid), csvField(r.tags || ''),
      Number(r.points || 0), Number(r.meters || 0), Number(r.rank || 1),
      csvField(r.level || '普通会员'), Number(r.redemptions || 0)
    ].join(',')),
    '',
    '--- 流水明细 ---',
    '时间,客户名称,识别码(wxid),积分变化,米数变化,说明',
    ...detailRows.map(d => [
      csvField(d.time), csvField(d.name), csvField(d.wxid),
      Number(d.delta || 0), Number(d.meters || 0), csvField(d.note || '')
    ].join(','))
  ];
  return lines.join(eol);
}

async function runExport() {
  published = undefined;
  context.notice = '';
  await exportPage();
  return { published, notice: context.notice };
}

function parseCsvDirect(text) {
  return context.parseCsv(text);
}

async function verifyTier1To4AndH2() {
  // JS-T1-01: All 5 command kinds in Full CSV (#下单, #积分, #推荐, #兑换, #退货)
  resetRankingState({ rankWeek: '2026-11-23' });
  await importFile(buildFullCSV(
    [{ name: '张敏', wxid: 'm_t1_01', points: 830, meters: 480, rank: 1, redemptions: 1 }],
    [
      { time: '2026-11-24 09:00:00', name: '张敏', wxid: 'm_t1_01', delta: 600, meters: 600, note: '正常采购' },
      { time: '2026-11-25 10:00:00', name: '张敏', wxid: 'm_t1_01', delta: 200, meters: 0, note: '积分奖励' },
      { time: '2026-11-26 11:00:00', name: '张敏', wxid: 'm_t1_01', delta: 300, meters: 0, note: '推荐奖励' },
      { time: '2026-11-27 12:00:00', name: '张敏', wxid: 'm_t1_01', delta: -150, meters: 0, note: '礼品兑换' },
      { time: '2026-11-28 13:00:00', name: '张敏', wxid: 'm_t1_01', delta: -120, meters: -120, note: '退货扣减' }
    ]
  ));
  assert.deepEqual(JSON.parse(JSON.stringify(context.data.ranking.map(r => [r.masked, r.meters, r.points]))), [['张*', 480, 500]]);

  // JS-T1-02: Weekly grouping & multi-week isolation
  const multiWeekCSV = buildFullCSV(
    [
      { name: '张敏', wxid: 'm_w_a', points: 1000, meters: 1000, rank: 1 },
      { name: '李华', wxid: 'm_w_b', points: 900, meters: 900, rank: 2 }
    ],
    [
      { time: '2026-11-17 10:00:00', name: '张敏', wxid: 'm_w_a', delta: 300, meters: 300, note: 'W1采购' },
      { time: '2026-11-18 10:00:00', name: '李华', wxid: 'm_w_b', delta: 450, meters: 450, note: 'W1采购' },
      { time: '2026-11-24 10:00:00', name: '张敏', wxid: 'm_w_a', delta: 500, meters: 500, note: 'W2采购' },
      { time: '2026-11-25 10:00:00', name: '李华', wxid: 'm_w_b', delta: 200, meters: 200, note: 'W2采购' },
      { time: '2026-12-01 10:00:00', name: '张敏', wxid: 'm_w_a', delta: 200, meters: 200, note: 'W3采购' },
      { time: '2026-12-02 10:00:00', name: '李华', wxid: 'm_w_b', delta: 250, meters: 250, note: 'W3采购' }
    ]
  );
  resetRankingState({ rankWeek: '2026-11-16' });
  await importFile(multiWeekCSV);
  assert.deepEqual(context.data.ranking.map(r => [r.masked, r.meters]), [['李*', 450], ['张*', 300]]);
  context.data.rankWeek = '2026-11-23';
  await importFile(multiWeekCSV);
  assert.deepEqual(context.data.ranking.map(r => [r.masked, r.meters]), [['张*', 500], ['李*', 200]]);

  // JS-T1-03: Ranking order & Top-10 truncation (12 customers unsorted)
  resetRankingState({ rankWeek: '2026-11-23' });
  const rawMeters = [300, 1100, 200, 900, 1200, 500, 100, 800, 600, 1000, 400, 700];
  await importFile(buildFullCSV(
    rawMeters.map((m, idx) => ({ name: '客' + String.fromCharCode(65 + idx), wxid: 'm_top_' + idx, points: m, meters: m, rank: idx + 1 })),
    rawMeters.map((m, idx) => ({ time: '2026-11-24 09:00:00', name: '客' + String.fromCharCode(65 + idx), wxid: 'm_top_' + idx, delta: m, meters: m, note: '采购' }))
  ));
  assert.equal(context.data.ranking.length, 10);
  assert.deepEqual(context.data.ranking.map(r => r.meters), [1200, 1100, 1000, 900, 800, 700, 600, 500, 400, 300]);
  assert.deepEqual(context.data.ranking.map(r => r.points), [500, 300, 200, 100, 100, 100, 100, 100, 100, 100]);

  // JS-T1-04: Deterministic tie-breaking (Format B & Format A)
  resetRankingState({ rankWeek: '2026-11-23' });
  await importFile(buildFullCSV(
    [
      { name: '赵一', wxid: 'm_tie_1', points: 500, meters: 500, rank: 1 },
      { name: '钱二', wxid: 'm_tie_2', points: 500, meters: 500, rank: 2 },
      { name: '孙三', wxid: 'm_tie_3', points: 600, meters: 600, rank: 3 }
    ],
    [
      { time: '2026-11-24 08:00:00', name: '赵一', wxid: 'm_tie_1', delta: 500, meters: 500, note: '采购' },
      { time: '2026-11-24 09:00:00', name: '钱二', wxid: 'm_tie_2', delta: 500, meters: 500, note: '采购' },
      { time: '2026-11-24 10:00:00', name: '孙三', wxid: 'm_tie_3', delta: 600, meters: 600, note: '采购' }
    ]
  ));
  assert.deepEqual(context.data.ranking.map(r => [r.masked, r.meters, r.points]), [
    ['孙*', 600, 500], ['赵*', 500, 300], ['钱*', 500, 200]
  ]);
  await importFile('周一,姓名,米数,省份\r\n2026-11-23,赵*,500,浙江\r\n2026-11-23,钱*,500,江苏\r\n');
  assert.deepEqual(context.data.ranking.map(r => [r.masked, r.province]), [['赵*', '浙江'], ['钱*', '江苏']]);

  // JS-T1-05: Reward modes (csv vs custom) & invalid custom reward protection
  resetRankingState({ rankWeek: '2026-11-23', rankRewardMode: 'csv' });
  await importFile('\uFEFF周一,姓名,米数,省份\r\n2026-11-23,王**,900,广东\r\n2026-11-23,李*,700,浙江\r\n2026-11-23,张*,500,江苏\r\n');
  let exp = await runExport();
  assert.match(exp.notice, /已生成/);
  assert.match(exp.published, /\+500 <small>积分/);
  assert.match(exp.published, /\+300 <small>积分/);
  assert.match(exp.published, /\+200 <small>积分/);

  context.data.rankRewardMode = 'custom';
  context.data.reward1 = 888;
  context.data.reward2 = 666;
  context.data.reward3 = 555;
  context.data.rewardOther = 222;
  exp = await runExport();
  assert.match(exp.notice, /已生成/);
  assert.match(exp.published, /\+888 <small>积分/);
  assert.match(exp.published, /\+666 <small>积分/);
  assert.match(exp.published, /\+555 <small>积分/);
  context.data.reward1 = -1;
  exp = await runExport();
  assert.match(exp.notice, /导出失败：请填写有效的非负整数奖励积分/);
  assert.equal(exp.published, undefined);

  // JS-T2-01: Empty & header-only CSVs (preserve prior accepted ranking)
  resetRankingState({ rankWeek: '2026-11-23' });
  await importFile('周一,姓名,米数,省份\r\n2026-11-23,王**,500,浙江\r\n');
  const baseline = context.data.ranking;
  for (const [csvText, expectedErr] of [
    ['', /请选择会员工作台导出的商城周榜或带流水明细的完整积分表/],
    [' \r\n\n ', /请选择会员工作台导出的商城周榜或带流水明细的完整积分表/],
    ['\uFEFF周一,姓名,米数\r\n', /这份商城周榜没有客户记录/],
    ['客户名称,识别码(wxid),标签,积分,累计米数,排名\n"王小明","m1","",500,500,1', /请选择会员工作台导出的商城周榜或带流水明细的完整积分表/],
    [buildFullCSV([{ name: '王小明', wxid: 'm1', points: 500, meters: 500, rank: 1 }], [{ time: '2026-11-02 10:00:00', name: '王小明', wxid: 'm1', delta: 500, meters: 500, note: '旧周' }]), /该周没有找到正向拿货流水/]
  ]) {
    await importFile(csvText);
    assert.match(context.notice, /生成周榜失败：/);
    assert.match(context.notice, expectedErr);
    assert.equal(context.data.ranking, baseline);
  }

  // JS-T2-02: Malformed CSV & unclosed quotes
  assert.throws(() => parseCsvDirect('时间,客户名称\n2026-11-24,"未闭合'), /CSV 引号未闭合/);
  for (const [badCsv, expectedErr] of [
    ['时间,客户名称,识别码(wxid),积分变化,米数变化,说明\n2026-11-24,"王小明,m1,100,100,"note"', /CSV 引号未闭合/],
    ['周一,姓名,米数,省份\n2026-11-23,王**,500', /商城周榜第 2 行格式不正确/],
    ['周一,姓名,米数,省份\n2026-11-23,王**,100.5,浙江', /商城周榜第 2 行格式不正确/],
    [buildFullCSV([], [{ time: '2026-11-24 10:00:00', name: '王小明', wxid: 'm1', delta: 100, meters: '100.5', note: '小数' }]).replace('"100.5"', '100.5'), /本周流水中有无效客户或米数/],
    [buildFullCSV([], [{ time: '2026-11-24 10:00:00', name: '王小明', wxid: '', delta: 100, meters: 100, note: '缺wxid' }]), /本周流水中有无效客户或米数/],
    [buildFullCSV([], [{ time: '2026-11-24 10:00:00', name: '', wxid: 'm1', delta: 100, meters: 100, note: '缺名' }]), /本周流水中有无效客户或米数/]
  ]) {
    await importFile(badCsv);
    assert.match(context.notice, /生成周榜失败：/);
    assert.match(context.notice, expectedErr);
    assert.equal(context.data.ranking, baseline);
  }
  for (const badWeek of ['2026-11-24', '2026-02-30', 'not-a-date']) {
    context.data.rankWeek = badWeek;
    await importFile(buildFullCSV([], [{ time: '2026-11-24 10:00:00', name: '王小明', wxid: 'm1', delta: 100, meters: 100, note: '采购' }]));
    assert.match(context.notice, /请选择排行榜所属周的周一日期/);
  }

  // JS-T2-03: Quoted fields, commas, escaped "", embedded newlines, BOM, LF vs CRLF
  const quotedRow = '2026-11-25 10:00:00,"张""敏"", 纺织","m_quote",300,300,"退货确认, 批次1\n已复核"';
  const parsedQuoted = parseCsvDirect('时间,客户名称,识别码(wxid),积分变化,米数变化,说明\n' + quotedRow);
  assert.equal(parsedQuoted.length, 2);
  assert.equal(parsedQuoted[1][1], '张"敏", 纺织');
  assert.equal(parsedQuoted[1][5], '退货确认, 批次1\n已复核');
  resetRankingState({ rankWeek: '2026-11-23' });
  await importFile('\uFEFF时间,客户名称,识别码(wxid),积分变化,米数变化,说明\n' + quotedRow);
  assert.deepEqual(context.data.ranking.map(r => [r.masked, r.meters]), [['张*****', 300]]);

  // JS-T2-04: Name masking & province validation boundaries
  resetRankingState({ rankWeek: '2026-11-23' });
  await importFile(buildFullCSV(
    [],
    [
      { time: '2026-11-24 09:00:00', name: '李', wxid: 'm_n1', delta: 500, meters: 500, note: '采购' },
      { time: '2026-11-24 09:01:00', name: '陈大', wxid: 'm_n2', delta: 400, meters: 400, note: '采购' },
      { time: '2026-11-24 09:02:00', name: '欧阳修远达摩克利斯', wxid: 'm_n3', delta: 300, meters: 300, note: '采购' },
      { time: '2026-11-24 09:03:00', name: '13800001234', wxid: 'm_n4', delta: 200, meters: 200, note: '采购' },
      { time: '2026-11-24 09:04:00', name: '@VIP', wxid: 'm_n5', delta: 100, meters: 100, note: '采购' }
    ]
  ));
  assert.deepEqual(context.data.ranking.map(r => r.masked), ['李*', '陈*', '欧*****', '会员**', '会员**']);
  await importFile('周一,姓名,米数,省份\n2026-11-23,李*,500,浙江\n2026-11-23,陈*,400,黑龙江\n');
  assert.deepEqual(context.data.ranking.map(r => r.province), ['浙江', '黑龙江']);
  for (const badProv of ['Zhejiang', '粤']) {
    await importFile(`周一,姓名,米数,省份\n2026-11-23,李*,500,${badProv}\n`);
    assert.match(context.notice, /商城周榜第 2 行格式不正确/);
  }

  // JS-T2-05: Week boundaries (Monday 00:00:00 vs Sunday 23:59:59 vs Cross-Year)
  resetRankingState({ rankWeek: '2026-12-28' });
  await importFile(buildFullCSV(
    [{ name: '跨年客户', wxid: 'm_ny', points: 2237, meters: 2237, rank: 1 }],
    [
      { time: '2026-12-27 23:59:59', name: '跨年客户', wxid: 'm_ny', delta: 999, meters: 999, note: '上周日末' },
      { time: '2026-12-28 00:00:00', name: '跨年客户', wxid: 'm_ny', delta: 100, meters: 100, note: '周一首秒' },
      { time: '2027-01-03 23:59:59', name: '跨年客户', wxid: 'm_ny', delta: 250, meters: 250, note: '周日末秒' },
      { time: '2027-01-04 00:00:00', name: '跨年客户', wxid: 'm_ny', delta: 888, meters: 888, note: '下周一首秒' }
    ]
  ));
  assert.deepEqual(context.data.ranking.map(r => [r.masked, r.meters]), [['跨***', 350]]);
  context.data.ranking[0].province = '浙江';
  exp = await runExport();
  assert.match(exp.published, /榜单 2026\.12\.28 — 2027\.01\.03/);

  // JS-T2-06: Zero & negative net meters
  resetRankingState({ rankWeek: '2026-11-23' });
  await importFile(buildFullCSV(
    [],
    [
      { time: '2026-11-24 09:00:00', name: '零净值', wxid: 'm_z1', delta: 200, meters: 200, note: '采购' },
      { time: '2026-11-25 09:00:00', name: '零净值', wxid: 'm_z1', delta: -200, meters: -200, note: '全退' },
      { time: '2026-11-25 10:00:00', name: '负净值', wxid: 'm_z2', delta: -150, meters: -150, note: '补录退货' },
      { time: '2026-11-26 10:00:00', name: '正净值', wxid: 'm_z3', delta: 50, meters: 50, note: '采购' }
    ]
  ));
  assert.deepEqual(context.data.ranking.map(r => [r.masked, r.meters]), [['正**', 50]]);
  await importFile(buildFullCSV(
    [],
    [
      { time: '2026-11-24 09:00:00', name: '零净值', wxid: 'm_z1', delta: 200, meters: 200, note: '采购' },
      { time: '2026-11-25 09:00:00', name: '零净值', wxid: 'm_z1', delta: -200, meters: -200, note: '全退' },
      { time: '2026-11-25 10:00:00', name: '负净值', wxid: 'm_z2', delta: -150, meters: -150, note: '退货' }
    ]
  ));
  assert.match(context.notice, /该周没有找到正向拿货流水/);

  // JS-T2-07 (R2 H2): Backdated return stamp assigned to effective week, NOT entry week
  const h2StampCSV = buildFullCSV(
    [{ name: '周老板', wxid: 'm_h2', points: 750, meters: 750, rank: 1 }],
    [
      { time: '2026-11-24 10:00:00', name: '周老板', wxid: 'm_h2', delta: 400, meters: 400, note: 'W1采购' },
      { time: '2026-11-30 10:00:00', name: '周老板', wxid: 'm_h2', delta: 500, meters: 500, note: 'W2采购' },
      { time: '2026-11-26 00:00:00', name: '周老板', wxid: 'm_h2', delta: -150, meters: -150, note: '实际退货 2026-11-26' }
    ]
  );
  resetRankingState({ rankWeek: '2026-11-30' });
  await importFile(h2StampCSV);
  assert.deepEqual(context.data.ranking.map(r => [r.masked, r.meters]), [['周**', 500]]);
  resetRankingState({ rankWeek: '2026-11-23' });
  await importFile(h2StampCSV);
  assert.deepEqual(context.data.ranking.map(r => [r.masked, r.meters]), [['周**', 250]]);

  // JS-T2-08 (R2 H2): Reversed records skipped by exportCSVPath before CSV export
  resetRankingState({ rankWeek: '2026-11-23' });
  await importFile(buildFullCSV(
    [
      { name: '他总', wxid: 'm_other', points: 400, meters: 400, rank: 1 },
      { name: '张敏', wxid: 'm_rev1', points: 300, meters: 300, rank: 2 },
      { name: '李华', wxid: 'm_rev2', points: 0, meters: 0, rank: 3 }
    ],
    [
      { time: '2026-11-24 09:00:00', name: '他总', wxid: 'm_other', delta: 400, meters: 400, note: '正常采购' },
      { time: '2026-11-24 10:00:00', name: '张敏', wxid: 'm_rev1', delta: 300, meters: 300, note: '有效采购' }
    ]
  ));
  assert.deepEqual(context.data.ranking.map(r => [r.masked, r.meters]), [['他*', 400], ['张*', 300]]);

  // JS-T3-01: Combined purchase + return + alias/merge + multi-week CSV + HTML XSS escape
  const mergedCsv = buildFullCSV(
    [{ name: '陈敏', wxid: 'wx_merged', points: 1900, meters: 1600, rank: 1, redemptions: 1 }],
    [
      { time: '2026-11-24 09:00:00', name: '盛泽陈老板', wxid: 'wx_merged', delta: 600, meters: 600, note: '正常采购' },
      { time: '2026-11-25 11:00:00', name: '陈敏', wxid: 'wx_merged', delta: -100, meters: -100, note: '退货扣减' },
      { time: '2026-11-26 14:00:00', name: '陈敏', wxid: 'wx_merged', delta: 200, meters: 200, note: '补单' },
      { time: '2026-11-27 15:00:00', name: '陈敏', wxid: 'wx_merged', delta: 500, meters: 0, note: '积分奖励' },
      { time: '2026-11-28 16:00:00', name: '陈敏', wxid: 'wx_merged', delta: -200, meters: 0, note: '礼品兑换' },
      { time: '2026-11-30 09:30:00', name: '陈敏', wxid: 'wx_merged', delta: 900, meters: 900, note: '下周采购' }
    ]
  );
  resetRankingState({ rankWeek: '2026-11-23', rankCaption: '规则<script>alert(1)</script>' });
  await importFile(mergedCsv);
  assert.deepEqual(context.data.ranking.map(r => [r.masked, r.meters]), [['盛****', 700]]);
  context.data.ranking[0].province = '江苏';
  exp = await runExport();
  assert.match(exp.published, /&lt;script&gt;alert\(1\)&lt;\/script&gt;/);
  assert.doesNotMatch(exp.published, /规则<script>alert\(1\)<\/script>|盛泽陈老板|陈敏|wx_merged/);
  resetRankingState({ rankWeek: '2026-11-30' });
  await importFile(mergedCsv);
  assert.deepEqual(context.data.ranking.map(r => [r.masked, r.meters]), [['陈*', 900]]);

  // JS-T4-01: Real-world textile wholesale workload (15 customers, 2 weeks, mixed orders/returns/rewards/provinces)
  const wholesale = [
    { wxid: 'wx_ws_01', name: '杭州华泰纺织林总', province: '浙江', w1: 12800, retW1: 0, bonus: 500, redeem: 200 },
    { wxid: 'wx_ws_02', name: '广州中大布业陈总', province: '广东', w1: 10500, retW1: -500, bonus: 300, redeem: 0 },
    { wxid: 'wx_ws_03', name: '盛泽东方丝绸吴总', province: '江苏', w1: 8400, retW1: 0, bonus: 0, redeem: 100 },
    { wxid: 'wx_ws_04', name: '石狮面料贸易许老板', province: '福建', w1: 6800, retW1: -400, bonus: 200, redeem: 0 },
    { wxid: 'wx_ws_05', name: '柯桥轻纺城周敏', province: '浙江', w1: 5200, retW1: 0, bonus: 100, redeem: 0 },
    { wxid: 'wx_ws_06', name: '深圳南油女装郑总', province: '广东', w1: 4300, retW1: -300, bonus: 0, redeem: 0 },
    { wxid: 'wx_ws_07', name: '常熟服装城孙老板', province: '江苏', w1: 3600, retW1: 0, bonus: 0, redeem: 0 },
    { wxid: 'wx_ws_08', name: '泉州晋江辅料蔡总', province: '福建', w1: 2900, retW1: 0, bonus: 100, redeem: 0 },
    { wxid: 'wx_ws_09', name: '海宁皮革布行钱总', province: '浙江', w1: 2100, retW1: 0, bonus: 0, redeem: 0 },
    { wxid: 'wx_ws_10', name: '东莞虎门面辅料沈总', province: '广东', w1: 1200, retW1: 0, bonus: 0, redeem: 0 },
    { wxid: 'wx_ws_11', name: '南通叠石桥家纺韩总', province: '江苏', w1: 1200, retW1: 0, bonus: 0, redeem: 0 },
    { wxid: 'wx_ws_12', name: '厦门思明成衣杨总', province: '福建', w1: 1000, retW1: -100, bonus: 0, redeem: 0 },
    { wxid: 'wx_ws_13', name: '宁波鄞州外贸朱总', province: '浙江', w1: 800, retW1: 0, bonus: 0, redeem: 0 },
    { wxid: 'wx_ws_14', name: '佛山禅城针织何总', province: '广东', w1: 600, retW1: 0, bonus: 0, redeem: 0 },
    { wxid: 'wx_ws_15', name: '苏州姑苏定制冯总', province: '江苏', w1: 400, retW1: 0, bonus: 0, redeem: 0 }
  ];
  const wsSummary = wholesale.map((c, idx) => ({
    name: c.name, wxid: c.wxid, points: c.w1 + c.retW1 + c.bonus - c.redeem,
    meters: c.w1 + c.retW1, rank: idx + 1, redemptions: c.redeem ? 1 : 0
  }));
  const wsDetails = [];
  for (const c of wholesale) {
    wsDetails.push({ time: '2026-11-24 09:00:00', name: c.name, wxid: c.wxid, delta: c.w1, meters: c.w1, note: '白坯布采购' });
    if (c.retW1 < 0) {
      wsDetails.push({ time: '2026-11-26 11:00:00', name: c.name, wxid: c.wxid, delta: c.retW1, meters: c.retW1, note: '退货色差扣减' });
    }
    if (c.bonus > 0) {
      wsDetails.push({ time: '2026-11-27 14:00:00', name: c.name, wxid: c.wxid, delta: c.bonus, meters: 0, note: '推荐奖励' });
    }
    if (c.redeem > 0) {
      wsDetails.push({ time: '2026-11-28 16:00:00', name: c.name, wxid: c.wxid, delta: -c.redeem, meters: 0, note: '礼品兑换' });
    }
    wsDetails.push({ time: '2026-11-30 10:00:00', name: c.name, wxid: c.wxid, delta: 500, meters: 500, note: '下周补货' });
  }
  resetRankingState({ rankWeek: '2026-11-23', rankRewardMode: 'csv' });
  await importFile(buildFullCSV(wsSummary, wsDetails));
  assert.equal(context.data.ranking.length, 10);
  assert.deepEqual(context.data.ranking.map(r => r.meters), [12800, 10000, 8400, 6400, 5200, 4000, 3600, 2900, 2100, 1200]);
  assert.equal(context.data.ranking[9].masked, '东*****');
  for (let i = 0; i < 10; i++) context.data.ranking[i].province = wholesale[i].province;
  exp = await runExport();
  assert.match(exp.notice, /已生成/);
  assert.equal((exp.published.match(/<div class="ranking-row">/g) || []).length, 10);
  assert.match(exp.published, /12,800 <small>米<\/small>/);
  assert.match(exp.published, /\+500 <small>积分<\/small>/);
  assert.match(exp.published, /\+300 <small>积分<\/small>/);
  assert.match(exp.published, /\+200 <small>积分<\/small>/);
  assert.match(exp.published, /\+100 <small>积分<\/small>/);
  assert.doesNotMatch(exp.published, /wx_ws_|杭州华泰纺织林总|南通叠石桥家纺韩总|白坯布|退货色差/);

  console.log('通过：Tier 1–4 周榜全流程及 R2 H2 回归断言全部通过');
}

verify().catch(error => { console.error(error); process.exitCode = 1; });
