#!/usr/bin/env python3
"""cnm13 v1.1.0 M 混搭版效果图（代码渲染示意，非真机截图，数据为示意）。"""
from PIL import Image, ImageDraw, ImageFont
import math, os

OUT = os.path.dirname(os.path.abspath(__file__))
SANS = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
SERIFB = "/usr/share/fonts/opentype/noto/NotoSerifCJK-Bold.ttc"
def F(s, b=False): return ImageFont.truetype(SERIFB if b else SANS, s)
RED=(230,0,18); BLUE=(47,91,255); GREEN=(18,196,139); AMBER=(245,158,11)
NAVY=(16,24,46)
NODES=[("香港 · HKT 01","VLESS · 订阅",38,GREEN),("台湾 · 台北 01","SS · 订阅",45,GREEN),
("日本 · 东京 02","Trojan · 订阅",62,GREEN),("韩国 · 首尔 01","TUIC · 订阅",71,GREEN),
("新加坡 · SG 03","Hy2 · 订阅",84,AMBER),("美国 · 洛杉矶 01","XHTTP · 订阅",148,AMBER)]

def pal(dark):
    return dict(bg=(11,17,34) if dark else (238,241,251),
        side=(14,21,40) if dark else (244,246,253),
        card=(22,30,51) if dark else (255,255,255),
        text=(242,245,255) if dark else (20,26,46),
        muted=(154,166,196) if dark else (107,117,144),
        line=(38,49,84) if dark else (221,227,242),
        chip=(35,46,77) if dark else (232,236,248))

def rr(d,box,r,fill=None,outline=None,w=1):
    d.rounded_rectangle(box,r,fill=fill,outline=outline,width=w)

def logo(d,x,y,s):
    try:
        im=Image.open(os.path.join(OUT,"..","assets","logo.png")).convert("RGBA")
        im.thumbnail((s,s)); return im
    except Exception:
        return None

def ring(d,cx,cy,r,frac,color,track):
    d.arc((cx-r,cy-r,cx+r,cy+r),-90,270,fill=track,width=6)
    d.arc((cx-r,cy-r,cx+r,cy+r),-90,-90+360*frac,fill=color,width=6)

def desktop(dark):
    W,H=1500,940; p=pal(dark)
    img=Image.new("RGB",(W,H),p['bg']); d=ImageDraw.Draw(img)
    d.rectangle((0,0,300,H),fill=p['side'])
    im=logo(d,0,0,52)
    if im: img.paste(im,(28,26),im)
    else: d.ellipse((28,26,80,78),fill=RED)
    d.text((92,34),"cnm13",font=F(30,True),fill=p['text'])
    d.text((94,70),"v1.1.0",font=F(15),fill=p['muted'])
    items=["主页","节点","订阅","策略组","链式代理","分流规则","日志","个人中心","设置"]
    y=130
    for i,t in enumerate(items):
        sel=i==0
        if sel: rr(d,(20,y-8,280,y+42),14,fill=BLUE)
        d.text((52,y+16),t,font=F(21,sel),fill=(255,255,255) if sel else p['text'],anchor="lm")
        y+=58
    rr(d,(20,H-170,280,H-36),20,fill=p['chip'])
    d.text((42,H-146),"系统代理",font=F(21,True),fill=p['text'])
    d.text((42,H-114),"已开启 · 2080",font=F(16),fill=p['muted'])
    rr(d,(42,H-82,112,H-46),18,fill=BLUE); d.ellipse((76,H-80,110,H-48),fill=(255,255,255))
    # hero
    rr(d,(332,28,W-32,300),28,fill=NAVY)
    d.text((368,58),"当前代理组 · 自动选择",font=F(18),fill=(154,166,196))
    d.text((W-70,58),"↓ 8.6 MB/s    ↑ 1.2 MB/s",font=F(19,True),fill=(255,255,255),anchor="rm")
    d.text((368,96),"香港 · HKT 01",font=F(52,True),fill=(255,255,255))
    d.text((368,168),"VLESS · 真延迟 38 ms · 已连接 00:12:34",font=F(18),fill=(154,166,196))
    pts=[(880,190),(950,150),(1010,205),(1080,225),(1150,180),(1230,150),(1400,150)]
    d.line(pts,fill=GREEN,width=5,joint="curve")
    x=368
    for i,t in enumerate(["规则","全局","绕过大陆","直连"]):
        w=104 if len(t)<4 else 128
        rr(d,(x,222,x+w,274),26,fill=RED if i==0 else (38,49,84))
        d.text((x+w/2,248),t,font=F(20,True),fill=(255,255,255),anchor="mm"); x+=w+14
    d.text((x+6,248),"TUN",font=F(18,True),fill=(255,255,255),anchor="lm")
    rr(d,(W-210,220,W-66,276),28,fill=RED)
    d.text((W-138,248),"断开",font=F(21,True),fill=(255,255,255),anchor="mm")
    # node cards
    cw=(W-332-32-28)//3; ch=250
    for i,(name,sub,ms,col) in enumerate(NODES):
        cx=332+(i%3)*(cw+14); cy=328+(i//3)*(ch+16)
        rr(d,(cx,cy,cx+cw,cy+ch),22,fill=p['card'],outline=BLUE if i==0 else p['line'],w=3 if i==0 else 1)
        d.text((cx+24,cy+28),name,font=F(24,True),fill=p['text'])
        d.text((cx+24,cy+68),sub,font=F(16),fill=p['muted'])
        if i==0:
            rr(d,(cx+24,cy+ch-58,cx+116,cy+ch-24),17,fill=(225,242,236))
            d.text((cx+70,cy+ch-41),"使用中",font=F(16,True),fill=(10,122,85),anchor="mm")
        ring(d,cx+cw-62,cy+ch-62,40,min(ms/300,1),col,p['chip'])
        d.text((cx+cw-62,cy+ch-72),str(ms),font=F(24,True),fill=p['text'],anchor="mm")
        d.text((cx+cw-62,cy+ch-44),"ms",font=F(12),fill=p['muted'],anchor="mm")
    img.save(f"{OUT}/desktop-{'dark' if dark else 'light'}.png")

def android(dark):
    W,H=640,1280; p=pal(dark)
    img=Image.new("RGB",(W,H),(11,17,40)); d=ImageDraw.Draw(img)
    seed=13
    for _ in range(90):
        seed=(seed*1103515245+12345)&0x7fffffff; x=seed/0x7fffffff*W
        seed=(seed*1103515245+12345)&0x7fffffff; y=seed/0x7fffffff*H*0.7
        d.ellipse((x,y,x+3,y+3),fill=(180,190,230))
    im=logo(d,0,0,44)
    if im: img.paste(im,(36,36),im)
    d.text((92,44),"cnm13",font=F(28,True),fill=(255,255,255))
    rr(d,(W-150,36,W-36,88),26,fill=(42,52,104))
    d.text((W-93,62),"规则",font=F(20,True),fill=(255,255,255),anchor="mm")
    ring(d,W//2,430,190,0.86,GREEN,(42,52,104))
    d.ellipse((W//2-125,305,W//2+125,555),fill=(30,39,82))
    d.arc((W//2-46,384,W//2+46,476),-60,240,fill=(255,255,255),width=13)
    d.line((W//2,368,W//2,438),fill=(255,255,255),width=13)
    d.text((W//2,700),"已连接",font=F(24,True),fill=GREEN,anchor="mm")
    d.text((W//2,752),"香港 · HKT 01",font=F(40,True),fill=(255,255,255),anchor="mm")
    d.text((W//2,800),"38 ms · ↓ 8.6 MB/s ↑ 1.2 MB/s",font=F(19),fill=(154,166,196),anchor="mm")
    rr(d,(32,880,W-32,1120),30,fill=(255,255,255))
    for i,(name,sub,ms,col) in enumerate(NODES[:4]):
        x=56+i*140
        if i==0: rr(d,(x-8,904,x+118,1096),18,fill=(232,236,248))
        parts=name.split(" · ")
        d.text((x,928),parts[0],font=F(22,True),fill=(20,26,46))
        d.text((x,962),parts[1] if len(parts)>1 else "",font=F(15),fill=(107,117,144))
        d.text((x,1036),str(ms),font=F(28,True),fill=col)
        d.text((x,1072),"ms",font=F(13),fill=(107,117,144))
    for i,t in enumerate(["主页","节点","订阅","薅羊毛","设置"]):
        d.text((W*(i*2+1)//10,1206),t,font=F(19,i==0),fill=GREEN if i==0 else (154,166,196),anchor="mm")
    img.save(f"{OUT}/android-{'dark' if dark else 'light'}.png")

def nodes(dark):
    W,H=640,1280; p=pal(dark)
    img=Image.new("RGB",(W,H),p['bg']); d=ImageDraw.Draw(img)
    d.text((36,44),"选择节点",font=F(38,True),fill=p['text'])
    rr(d,(W-170,40,W-36,94),27,fill=p['chip'])
    d.text((W-103,67),"搜索",font=F(18),fill=p['muted'],anchor="mm")
    d.text((40,128),"订阅 · 6 个",font=F(17,True),fill=p['muted'])
    cols=[(252,232,233),(227,235,253),(255,241,214),(233,228,253),(223,245,234),(252,228,241)]
    y=170
    for i,(name,sub,ms,col) in enumerate(NODES):
        sel=i==0
        rr(d,(28,y,W-28,y+128),22,fill=(232,236,248) if sel and not dark else p['card'],
           outline=BLUE if sel else p['line'],w=2 if sel else 1)
        d.ellipse((52,y+26,124,y+98),fill=cols[i])
        d.text((88,y+62),name[0],font=F(30,True),fill=(20,26,46),anchor="mm")
        d.text((146,y+34),name,font=F(25,True),fill=p['text'])
        if sel: d.text((146+len(name)*25+16,y+34),"✓",font=F(26,True),fill=BLUE)
        d.text((146,y+76),sub.split(" · ")[0],font=F(17),fill=p['muted'])
        d.text((W-56,y+40),f"{ms} ms",font=F(23,True),fill=col,anchor="rm")
        y+=148
    img.save(f"{OUT}/nodes-{'dark' if dark else 'light'}.png")

if __name__=="__main__":
    for dark in (False,True):
        desktop(dark); android(dark); nodes(dark)
    print("mockups done")
