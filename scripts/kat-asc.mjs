#!/usr/bin/env node
// Kat Store releases. No third-party packages. Mutations require an explicit command.
import { execFileSync } from 'node:child_process';
import { resolve, join } from 'node:path';
import { mkdtempSync, readdirSync, writeFileSync, existsSync, readFileSync, lstatSync } from 'node:fs';
import { homedir } from 'node:os';
import { sign, createPrivateKey } from 'node:crypto';
import assert from 'node:assert/strict';
import { tmpdir } from 'node:os';

process.on('uncaughtException', e => {console.error(e.message); process.exit(1);});
const [command = 'status', target, version, number, file, ...extra] = process.argv.slice(2);
const help = `kat-asc status
kat-asc check|upload ios|macos VERSION BUILD ARCHIVE.xcarchive
kat-asc prepare|submit ios|macos VERSION BUILD RELEASE-NOTES.json
Check and status are read-only. Prepare creates the version using an already
processed build. Submit sends only that version to App Review. Automatic release
is supported when already enabled for the preceding version.`;
if (['help','--help','-h'].includes(command)) {
  console.log(help);
  process.exit(0);
}
const platform = target === 'ios' ? 'IOS' : target === 'macos' ? 'MAC_OS' : null;
if (command === 'status' ? process.argv.length > 3 :
    (!['check','upload','prepare','submit'].includes(command) || !platform ||
     !/^\d+\.\d+(\.\d+)?$/.test(version) || !/^\d+$/.test(number) || !file || extra.length)) {
  console.error(help);
  process.exit(2);
}

const home = homedir() + '/.appstoreconnect';
const appId = '6822496243';
const bundleId = 'app.kattranslator';
function privateFile(path) {
  const stat = lstatSync(path);
  assert(stat.isFile() && stat.uid === process.getuid() && !(stat.mode & 0o077), 'Expected a private file owned by the current user');
  return readFileSync(path);
}
const { issuer, keyId, teamId, bundleId: configured } = JSON.parse(privateFile(home + '/kat.json'));
assert.equal(configured, bundleId);
assert.match(teamId, /^[A-Z0-9]{10}$/);
assert.match(issuer, /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i);
assert.match(keyId, /^[A-Z0-9]{10}$/);
const keyPath = home + '/private_keys/AuthKey_' + keyId + '.p8';
const key = createPrivateKey(privateFile(keyPath));
function token() {
  const iat = Math.floor(Date.now()/1000) - 5;
  const encode = obj => Buffer.from(JSON.stringify(obj)).toString('base64url');
  const input = encode({alg:'ES256', kid:keyId, typ:'JWT'}) + '.' +
    encode({iss:issuer, iat, exp:iat+300, aud:'appstoreconnect-v1'});
  return input + '.' + sign('sha256', Buffer.from(input), {key, dsaEncoding:'ieee-p1363'}).toString('base64url');
}
async function request(path, method = 'GET', data) {
  assert.match(path, /^\/[a-zA-Z]+(?:[/?]|$)/);
  const r = await fetch('https://api.appstoreconnect.apple.com/v1' + path, {
    method, redirect:'error', signal:AbortSignal.timeout(30000),
    headers: {Authorization:'Bearer ' + token(), 'Content-Type':'application/json'},
    body: data ? JSON.stringify({data}) : undefined,
  });
  const result = r.status === 204 ? {} : await r.json();
  if (!r.ok) {
    const errors = (result.errors || []).map(e => [e.code, e.detail, e.source, e.meta?.associatedErrors]);
    throw Error(method + ' ' + path + ' HTTP ' + r.status + ' ' + JSON.stringify(errors).slice(0,2000));
  }
  return result;
}
const get = async path => (await request(path)).data;
const app = await get('/apps/' + appId + '?fields[apps]=bundleId,name');
assert.equal(app.attributes.bundleId, bundleId);
const appPath = '/apps/' + appId;
const versionPath = '/appStoreVersions/';
const ref = (type,id) => ({data:{type,id}});
const status = v => v.attributes.appVersionState ?? v.attributes.appStoreState;
async function versions(platform) {
  return get(appPath + '/appStoreVersions?filter[platform]=' + platform + '&limit=5');
}
async function linkedBuild(v) {
  return get(versionPath + v.id + '/build');
}

async function show() {
  await Promise.all(['IOS','MAC_OS'].map(async p=>{
    const v = (await versions(p))[0];
    const b = await linkedBuild(v);
    console.log(p, v.attributes.versionString, b?.attributes.version ?? 'no build', status(v), v.attributes.releaseType);
  }));
  const r = await request('/builds?filter[app]='+appId+'&sort=-uploadedDate&limit=6&include=preReleaseVersion');
  for (const b of r.data) {
    const pre = r.included?.find(p=>p.id===b.relationships.preReleaseVersion.data?.id);
    console.log('Build', pre?.attributes.platform,pre?.attributes.version,b.attributes.version,b.attributes.processingState);
  }
}

function archiveInfo(archive) {
  const plist = path => JSON.parse(execFileSync('/usr/bin/plutil', ['-convert','json','-o','-',path]));
  const props = JSON.parse(execFileSync('/usr/bin/plutil', ['-extract','ApplicationProperties','json','-o','-',join(archive,'Info.plist')]));
  assert.match(props.ApplicationPath, /^Applications\/[^/]+\.app$/);
  const app = join(archive,'Products',props.ApplicationPath);
  const mac = platform === 'MAC_OS';
  const info = plist(join(app, mac ? 'Contents/Info.plist' : 'Info.plist'));
  for (const p of [props, info]) {
    assert.equal(p.CFBundleIdentifier, bundleId, 'Wrong app or Direct archive');
    assert.equal(p.CFBundleShortVersionString, version, 'Wrong version');
    assert.equal(p.CFBundleVersion, number, 'Wrong build');
  }
  assert.equal(props.Team, teamId, 'Wrong team');
  assert.equal(info.DTPlatformName, mac ? 'macosx' : 'iphoneos');
  const identity = plist(join(app,mac ? 'Contents/Resources/BuildIdentity.plist' : 'BuildIdentity.plist'));
  assert.equal(identity.configuration,'Release');
  assert.equal(identity.platform,info.DTPlatformName);
  assert.equal(identity.identifier,(mac?'mac-':'ios-')+identity.sha256.slice(0,16));
  assert.equal(info.ITSAppUsesNonExemptEncryption,false,'Check export compliance');
  if (mac) {
    assert.equal(info.KatBuildProfile,'mac-app-store');
    const entitlements = execFileSync('/usr/bin/codesign',['-d','--entitlements','-','--xml',app],{stdio:['ignore','pipe','pipe']});
    const rights = JSON.parse(execFileSync('/usr/bin/plutil',['-convert','json','-o','-','--','-'],{input:entitlements}));
    assert.equal(rights['com.apple.security.app-sandbox'],true,'Mac App Store requires sandboxing');
    assert(!info.SUPublicEDKey && !info.SUFeedURL && !existsSync(join(app,'Contents/Frameworks/Sparkle.framework')));
  } else {
    const ids = ['PlugIns','Extensions'].flatMap(dir => readdirSync(join(app,dir))
      .filter(f=>f.endsWith('.appex')).map(f=>{
        const ext = plist(join(app,dir,f,'Info.plist'));
        assert.equal(ext.CFBundleShortVersionString,version);
        assert.equal(ext.CFBundleVersion,number);
        return ext.CFBundleIdentifier;
      }));
    assert.deepEqual(ids.sort(),[bundleId+'.downloads',bundleId+'.translation']);
    assert(readdirSync(join(archive,'Products/OnDemandResources')).some(f=>f.endsWith('.assetpack')));
    assert(existsSync(join(app,'OnDemandResources.plist')), 'Missing Store resources');
  }
  execFileSync('/usr/bin/codesign',['--verify','--deep','--strict',app]);
  console.log(platform,version,number,identity.identifier,'archive checks passed');
}

async function findBuild() {
  const result = await request('/builds?filter[app]='+appId+'&filter[version]='+number+'&include=preReleaseVersion&limit=100');
  assert(!result.links?.next,'Ambiguous build search');
  return result.data.filter(b => b.attributes.version === number).map(b => {
    const pre = result.included?.find(p=>p.type==='preReleaseVersions' && p.id===b.relationships.preReleaseVersion.data.id);
    assert(pre,'Missing platform or version');
    return {build:b, ...pre.attributes};
  }).filter(x=>x.platform===platform);
}

async function upload() {
  const archive = resolve(file);
  assert(archive.endsWith('.xcarchive'));
  archiveInfo(archive);
  const existing = await findBuild();
  if (existing.length) {
    console.log('Build number already used on',platform,existing.map(b=>b.version).join(', '));
    if (command === 'upload') throw Error('Refusing duplicate upload');
  }
  if (command === 'check') return;
  const dir = mkdtempSync(join(tmpdir(),'kat-store-'));
  const options = join(dir,'ExportOptions.plist');
  const settings = {destination:'upload', method:'app-store-connect', teamID:teamId,
    manageAppVersionAndBuildNumber:false, signingStyle:'automatic', uploadSymbols:true};
  writeFileSync(options, execFileSync('/usr/bin/plutil',['-convert','xml1','-o','-','--','-'],
    {input:JSON.stringify(settings)}), {mode:0o600});
  // Xcode creates the embedded profile and signature during Mac export.
  // Both must be readable by the user running the installed app (ITMS-90255).
  const mask = platform === 'MAC_OS' ? process.umask(0o022) : null;
  try {
    execFileSync('/usr/bin/xcrun',['xcodebuild','-exportArchive','-archivePath',archive,
      '-exportPath',join(dir,'upload'),'-exportOptionsPlist',options,'-allowProvisioningUpdates',
      '-authenticationKeyPath',keyPath,'-authenticationKeyID',keyId,'-authenticationKeyIssuerID',issuer],
      {stdio:'inherit',env:{...process.env,DEVELOPER_DIR:process.env.DEVELOPER_DIR || '/Applications/Xcode.app/Contents/Developer'}});
  } finally {
    if (mask !== null) process.umask(mask);
  }
  console.log('Check processing with kat-asc status before preparing a version.');
}

async function release() {
  const document = JSON.parse(readFileSync(file));
  if (document.version != null) assert.equal(document.version,version);
  if (document.build != null) assert.equal(String(document.build),number);
  const notes = document[target];
  assert(notes && Object.keys(notes).length && Object.values(notes).every(
    s=>typeof s==='string' && s.trim() && s.length<=4000), 'Check release notes');
  const [matches, history] = await Promise.all([findBuild(),versions(platform)]);
  assert(matches.length===1 && matches[0].version===version,'Expected a unique build matching the requested version');
  const b = matches[0].build;
  assert(b.attributes.processingState==='VALID' && !b.attributes.expired &&
    b.attributes.usesNonExemptEncryption===false, 'Check processing and export compliance');
  const locales = v => get(versionPath+v.id+'/appStoreVersionLocalizations?limit=100');
  const checkLanguages = rows => assert.deepEqual(rows.map(l=>l.attributes.locale).sort(),Object.keys(notes).sort(),
    'Release notes must match all App Store locales');
  let v = history.find(x=>x.attributes.versionString===version);
  if (!v) {
    const prev = history[0];
    assert(command==='prepare' && status(prev)==='READY_FOR_DISTRIBUTION' &&
      prev.attributes.releaseType==='AFTER_APPROVAL', 'Check the preceding release and approval mode');
    assert(version.localeCompare(prev.attributes.versionString,'en',{numeric:true})>0,'Expected newer version');
    checkLanguages(await locales(prev));
    const result = await request('/appStoreVersions','POST',{type:'appStoreVersions',
      attributes:{versionString:version,platform,releaseType:prev.attributes.releaseType},
      relationships:{app:ref('apps',appId),build:ref('builds',b.id)}});
    v = result.data;
  }
  assert(v.attributes.platform===platform && v.attributes.versionString===version);
  assert.equal(v.attributes.releaseType,'AFTER_APPROVAL');
  assert.equal(status(v),'PREPARE_FOR_SUBMISSION','Version already submitted or no longer editable');
  assert.equal((await linkedBuild(v))?.id,b.id,'Different build selected');
  const rows = await locales(v);
  checkLanguages(rows);
  if (command==='prepare') {
    const prev = history.find(x=>status(x)==='READY_FOR_DISTRIBUTION');
    assert(prev);
    const old = await locales(prev);
    for (const l of rows) {
      const current = l.attributes.whatsNew;
      const previous = old.find(x=>x.attributes.locale===l.attributes.locale)?.attributes.whatsNew;
      assert(!current || current===previous || current===notes[l.attributes.locale],
        'Existing release notes were changed independently');
    }
    for (const l of rows) {
      const whatsNew = notes[l.attributes.locale];
      if (l.attributes.whatsNew!==whatsNew) await request('/appStoreVersionLocalizations/'+l.id,'PATCH',
        {type:l.type,id:l.id,attributes:{whatsNew}});
    }
    const saved = await locales(v);
    checkLanguages(saved);
    assert(saved.every(l=>l.attributes.whatsNew===notes[l.attributes.locale]));
    console.log('Prepared',platform,version,number,Object.keys(notes).join(', '),'AFTER_APPROVAL');
    return;
  }
  assert(rows.every(l=>l.attributes.whatsNew===notes[l.attributes.locale]),'Release notes do not match');
  const pending = await get(appPath+'/reviewSubmissions?filter[platform]='+platform+'&limit=100');
  assert(!pending.some(s=>['WAITING_FOR_REVIEW','IN_REVIEW','READY_FOR_REVIEW','UNRESOLVED_ISSUES','COMPLETING','CANCELING'].includes(s.attributes.state)),
    'Inspect existing review submissions before proceeding');
  const {data:review} = await request('/reviewSubmissions','POST',{type:'reviewSubmissions',
    attributes:{platform},relationships:{app:ref('apps',appId)}});
  assert.equal(review.attributes.platform,platform);
  const {data:item} = await request('/reviewSubmissionItems','POST',{type:'reviewSubmissionItems',
    relationships:{reviewSubmission:ref('reviewSubmissions',review.id),appStoreVersion:ref('appStoreVersions',v.id)}});
  const path = '/reviewSubmissions/'+review.id;
  const items = await get(path+'/items?include=appStoreVersion');
  assert(items.length===1 && items[0].id===item.id && items[0].relationships.appStoreVersion.data.id===v.id);
  const {data:sent} = await request(path,'PATCH',{type:'reviewSubmissions',id:review.id,attributes:{submitted:true}});
  console.log(platform,version,number,sent.attributes.state,sent.attributes.submittedDate);
}

if (command==='status') await show();
else if (command==='check' || command==='upload') await upload();
else await release();
