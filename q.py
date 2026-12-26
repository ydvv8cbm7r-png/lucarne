import json,urllib.request,urllib.parse,time
def q(term):
    u="https://api.deezer.com/search?"+urllib.parse.urlencode(dict(q=term,limit=25))
    try:
        r=json.load(urllib.request.urlopen(u,timeout=20)); d=r.get("data",[])
        print("Q",term,"->",len(d),r.get("error"),[(x["title"],x["artist"]["name"],x["album"]["title"],x["album"]["cover_xl"][-34:]) for x in d[:3]])
        if d:
            for s in("1000x1000","1400x1400","1900x1900"):
                b=urllib.request.urlopen(d[0]["album"]["cover_xl"].replace("1000x1000",s),timeout=20).read(); print("Q  taille",s,len(b))
    except Exception as e: print("Q",term,"ERREUR",e)
for t in("pnl au dd","tame impala the less i know the better","gradur ne reviens pas","jul bande organisee","ninho lettre a une femme","don toliver no pole","yoasobi 夜に駆ける"): q(t)
