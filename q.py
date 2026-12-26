import json,urllib.request,urllib.parse,time
def q(term,entity,c):
    u="https://itunes.apple.com/search?"+urllib.parse.urlencode(dict(term=term,media="music",entity=entity,limit=25,country=c))
    try:
        r=json.load(urllib.request.urlopen(u,timeout=20))["results"]
        print("Q",c,entity,term,"->",len(r),[(x.get("trackName"),x.get("artistName"),x.get("collectionName")) for x in r[:5]])
    except Exception as e: print("Q",c,entity,term,"ERREUR",e)
    time.sleep(3.5)
for c in("us","fr"):
    q("pnl au dd","song",c);q("pnl deux freres","album",c);q("tame impala currents","album",c);q("gradur ne reviens pas","song",c);q("don toliver no idea","song",c);q("jul bande organisee","song",c);q("ninho lettre a une femme","song",c)
