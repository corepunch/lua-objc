#!/usr/bin/env python3
"""Stage and verify Clip Join media on an explicitly selected editable iOS version.

No review submission is done here. With no --apply, check the local inputs only.
The signed build and every localized storefront must be confirmed before review.
"""
import argparse
import hashlib
import json
import re
import shutil
from pathlib import Path
import subprocess

APP = '6843596008'
MEDIA = {'iphone': ('IPHONE_67', (1320,2868)), 'ipad': ('IPAD_PRO_3GEN_129', (2048,2732))}
LOCALES=tuple(json.loads(Path(__file__).with_name('store-metadata.json').read_text()))
SLOTS=('join','text','stickers','filters','trim','format')

def asc(*params, readonly=False):
    return json.loads(subprocess.check_output(
        ['asc', *(['--read-only'] if readonly else []), *map(str,params)], text=True))

def digest(p):
    data=hashlib.md5(usedforsecurity=False)
    with p.open('rb') as f:
        for chunk in iter(lambda: f.read(1024*1024), b''):
            data.update(chunk)
    return data.hexdigest()

def shots(folder, part):
    display,size=MEDIA[part]
    files=sorted(p for p in folder.iterdir() if p.suffix.lower() in {'.png','.jpg','.jpeg'})
    if tuple(p.stem for p in files)!=tuple(f'{i:02d}-{slot}' for i,slot in enumerate(SLOTS,1)):
        raise ValueError(f'Expected precisely six ordered screenshots in {folder}')
    from PIL import Image
    for p in files:
        with Image.open(p) as im:
            if im.size!=size: raise ValueError(f'Wrong dimensions in {p}: {im.size}')
            im.verify()
    values=[digest(p) for p in files]
    if len(set(values))!=6: raise ValueError(f'Duplicate screenshots in {folder}')
    return files,values

def video(path):
    if not shutil.which('ffprobe'):
        from imageio_ffmpeg import get_ffmpeg_exe
        probed=subprocess.run([get_ffmpeg_exe(),'-hide_banner','-i',str(path)],capture_output=True,text=True)
        log=probed.stderr
        hms=re.search(r'Duration: (\d+):(\d+):([\d.]+)',log)
        seconds=sum(float(value)*factor for value,factor in zip(hms.groups(),(3600,60,1))) if hms else 0
        v=[line for line in log.splitlines() if 'Video:' in line]
        a=[line for line in log.splitlines() if 'Audio:' in line]
        if (len(v)!=1 or len(a)!=1 or not 15<=seconds<=30
            or not all(word in v[0] for word in ('h264','886x1920','yuv420p','30 fps'))
            or 'aac' not in a[0] or 'stereo' not in a[0] or not re.search(r'(44100|48000) Hz',a[0])):
            raise ValueError(f'Incorrect App Preview encoding: {path}\n{log}')
        return digest(path)
    report=json.loads(subprocess.check_output(['ffprobe','-v','error','-show_streams','-show_format','-of','json',str(path)],text=True))
    video,audio=([i for i in report['streams'] if i['codec_type']==k] for k in ('video','audio'))
    if len(video)!=1 or len(audio)!=1: raise ValueError(f'Expected one video and one audio stream: {path}')
    v,a=video[0],audio[0]
    if (v['codec_name'],v['width'],v['height'],v['pix_fmt'])!=('h264',886,1920,'yuv420p'):
        raise ValueError(f'Incorrect portrait App Preview encoding: {path}')
    if not (15<=float(report['format']['duration'])<=30) or v['avg_frame_rate']!='30/1':
        raise ValueError(f'Incorrect App Preview duration or frame rate: {path}')
    if a['codec_name']!='aac' or a['channels']!=2 or a['sample_rate'] not in {'44100','48000'}:
        raise ValueError(f'Incorrect App Preview audio: {path}')
    return digest(path)

def localizations(version):
    draft=asc('api','GET',f'/v1/appStoreVersions/{version}?include=app',readonly=True)
    found=draft['data']
    if found['id']!=version or found['attributes']['platform']!='IOS':
        raise ValueError('Not the expected iOS version')
    if not any(x['id']==APP and x['type']=='apps' for x in draft.get('included',[])):
        raise ValueError('App ID mismatch')
    if found['attributes']['appStoreState'] not in {'PREPARE_FOR_SUBMISSION','DEVELOPER_REJECTED'}:
        raise ValueError('Draft is not editable')
    loc=asc('api','GET',f'/v1/appStoreVersions/{version}/appStoreVersionLocalizations?limit=50',readonly=True)
    result={x['attributes']['locale']:x['id'] for x in loc['data']}
    if set(result)!=set(LOCALES):
        raise ValueError(f'Locale mismatch: {sorted(result)}')
    return result

def ready(attributes):
    return attributes['assetDeliveryState']['state']=='COMPLETE'

def show_videos(loc):
    r=asc('video-previews','list','--version-localization',loc,readonly=True)
    return [p for e in r['sets'] if e['set']['attributes']['previewType']=='IPHONE_67' for p in e['previews']]

def check_shots(version,loc,tag,part,expected):
    sets=asc('api','GET',f'/v1/appStoreVersionLocalizations/{loc}/appScreenshotSets?limit=50',readonly=True)
    kind='APP_'+MEDIA[part][0]
    target=[s for s in sets['data'] if s['attributes']['screenshotDisplayType']==kind]
    if len(target)!=1: raise ValueError(f'Wrong screenshot set count in {tag}/{part}')
    found=asc('api','GET',f"/v1/appScreenshotSets/{target[0]['id']}/appScreenshots?limit=10",readonly=True)
    attrs=[i['attributes'] for i in found['data']]
    if len(attrs)!=len(expected) or not all(ready(i) for i in attrs) or [a['sourceFileChecksum'] for a in attrs]!=expected:
        raise ValueError(f'Screenshot set incomplete or mismatched: {tag}/{part}')
    return found

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--version-id',required=True)
    parser.add_argument('--locale',choices=LOCALES,required=True)
    parser.add_argument('--screens',type=Path,help='The locale folder with iphone/ and ipad/')
    parser.add_argument('--device',choices=MEDIA,help='Stage one still set; both are required before review')
    parser.add_argument('--preview',type=Path,help='One finished iPhone Preview')
    parser.add_argument('--poster',default='00:00:02:00')
    parser.add_argument('--receipts',type=Path,required=True)
    parser.add_argument('--apply',action='store_true',help='Replace requested draft placements and verify them')
    parser.add_argument('--verify',action='store_true',help='Check the remote checksums and states without upload')
    parser.add_argument('--stage-preview',action='store_true',help='Upload a new preview without waiting for Apple’s movie transcoder')
    args=parser.parse_args()
    if not args.screens and not args.preview:
        parser.error('Supply --screens or --preview')
    parts=(args.device,) if args.device else MEDIA
    jobs={part:shots(args.screens/part,part) for part in parts} if args.screens else {}
    video_md5=video(args.preview) if args.preview else None
    if args.stage_preview and (jobs or args.apply or args.verify or not args.preview):
        parser.error('--stage-preview is a preview-only operation')
    if not (args.apply or args.verify or args.stage_preview):
        print(f'{args.locale}: local media checks passed')
        return
    loc=localizations(args.version_id)[args.locale]
    out=args.receipts/args.locale
    out.mkdir(parents=True,exist_ok=True)
    def save(name,data):
        (out/(name+'.json')).write_text(json.dumps(data,ensure_ascii=False,indent=2))
    for part,(_,expected) in jobs.items():
        cmd=('screenshots','upload','--app',APP,'--version-localization',loc,
            '--path',args.screens/part,'--device-type',MEDIA[part][0],'--replace')
        if args.apply:
            save(part+'-plan',asc(*cmd,'--dry-run',readonly=True))
            save(part+'-upload',asc(*cmd,'--confirm','--concurrency','3'))
        save(part+'-readback',check_shots(args.version_id,loc,args.locale,part,expected))
    if args.preview:
        old=show_videos(loc)
        matching=[p for p in old if p['attributes']['sourceFileChecksum']==video_md5]
        if args.stage_preview:
            if old and (len(old)!=1 or len(matching)!=1):
                raise ValueError(f'Unexpected draft preview in {args.locale}; will not append or delete')
            if not old:
                cmd=('video-previews','upload','--version-localization',loc,'--path',args.preview,
                    '--device-type','IPHONE_67','--skip-existing')
                save('preview-stage-plan',asc(*cmd,'--dry-run',readonly=True))
                save('preview-stage-upload',asc(*cmd))
            live=show_videos(loc)
            if len(live)!=1 or live[0]['attributes']['sourceFileChecksum']!=video_md5:
                raise ValueError(f'Failed to verify staged preview for {args.locale}')
            save('preview-staged',live)
            print(f'{args.locale}: preview staged; no review submission')
            return
        if args.apply and (len(old)!=1 or len(matching)!=1):
            cmd=('video-previews','upload','--version-localization',loc,'--path',args.preview,
                '--device-type','IPHONE_67','--replace','--time-code',args.poster)
            save('preview-plan',asc(*cmd,'--dry-run',readonly=True))
            save('preview-upload',asc(*cmd,'--confirm'))
        live=show_videos(loc)
        if len(live)!=1: raise ValueError(f'Unexpected preview count in {args.locale}')
        attr=live[0]['attributes']
        if not ready(attr) or attr['videoDeliveryState']['state']!='COMPLETE':
            raise ValueError(f'Apple still processing {args.locale}: {attr["videoDeliveryState"]}')
        if attr['sourceFileChecksum']!=video_md5:
            raise ValueError(f'Preview checksum mismatch: {args.locale}')
        if args.apply and attr['previewFrameTimeCode']!=args.poster:
            save('poster-update',asc('video-previews','set-poster-frame','--id',live[0]['id'],'--time-code',args.poster))
            live=show_videos(loc)
            attr=live[0]['attributes']
        if attr['previewFrameTimeCode']!=args.poster or not attr.get('videoUrl'):
            raise ValueError(f'Unconfirmed poster or stream URL for {args.locale}')
        save('preview-readback',live)
    print(f'{args.locale}: {len(jobs)} screenshot groups, {bool(args.preview)} preview verified')

if __name__=='__main__':
    main()
