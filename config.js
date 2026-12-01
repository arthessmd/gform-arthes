const db = supabase.createClient('https://qyeawqakvfapezprggws.supabase.co', 'sb_publishable_fxU1FTE51djh8wW0AjQQpQ_RhSjZBdt');
const $ = s => document.querySelector(s);
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const fmt = d => new Date(d + 'T00:00:00').toLocaleDateString('en-US', { month: 'long', day: 'numeric' }).toUpperCase();
const clone = o => JSON.parse(JSON.stringify(o));
const SEP = '+'.repeat(50);
/* Pertanyaan bawaan. type: text | tel | num | long. "export" = label di teks bracket (dijaga agar format lama tidak berubah) */
const Q = (id, label, type, req, x) => ({ id, label, type, required: !!req, ...x });
const DEF = {
  team: [Q('team_name','Nama tim','text',1,{unique:1,export:'Nama Tim'}), Q('leader','Nama leader','text',1,{export:'Nama Leader'}),
    Q('whatsapp','No. WhatsApp','tel',1,{export:'No. WhatsApp'}), Q('game_id','ID game leader','num',1,{export:'ID Game Leader'}),
    ...[1,2,3,4,5].map(n => Q('p'+n,'Nickname pemain '+n,'text',1,{export:'Nickname Pemain '+n})),
    Q('subs','Cadangan (pisahkan dengan koma)','text',0,{export:'Cadangan'})],
  solo: [Q('name','Nama','text',1,{export:'Nama'}), Q('game_id','ID game','num',1,{unique:1,export:'ID Game'}), Q('whatsapp','No. WhatsApp','tel',1,{export:'No. WhatsApp'})]
};
/* Teks ini bisa langsung ditempel di kotak grup pada web bracket */
function toTxt(f, rs) {
  const fl = f.fields || DEF;
  const blk = k => rs.filter(r => (r.kind || 'team') === k).map(r => SEP + '\n' + (fl[k] || []).map(q => {
    let v = (r.answers || {})[q.id] ?? '';
    if (q.id === 'subs') v = String(v).split(',').map(s => s.trim()).filter(Boolean).join(', ');
    return (q.export || q.label) + ' : ' + v;
  }).join('\n'));
  const T = blk('team'), S = blk('solo');
  let out = f.title + '\n\n' + T.join('\n\n');
  if (S.length) out += (T.length ? '\n\n' : '') + 'SOLO\n\n' + S.join('\n\n');
  return out + '\n';
}
function save(name, blob) { const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = name; a.click(); URL.revokeObjectURL(a.href); }
async function copy(t) {
  try { await navigator.clipboard.writeText(t); return true; } catch (e) {
    const x = document.createElement('textarea'); x.value = t; document.body.append(x); x.select();
    const ok = document.execCommand('copy'); x.remove(); return ok;
  }
}
let _tt; function toast(m, bad) {
  const t = $('#toast'); t.textContent = m; t.className = 'show' + (bad ? ' bad' : ''); clearTimeout(_tt); _tt = setTimeout(() => t.className = '', 2600);
}
