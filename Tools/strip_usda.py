# 고품질 모델로 바꿔 끼워 보이지 않게 된 원래 오브젝트를 USD 파일에서 지워 메모리를 줄여요
#
# AssetSwap.json 의 hidePrefix / hideExact 에 적힌 이름의 오브젝트(def 블록)를 통째로 지워요.
# 재질(Material)과 셰이더는 남겨요. 더 지울 이름 앞부분은 EXTRA 환경 변수로 쉼표로 이어서 줘요.
#
# 사용 (macOS의 USD 도구: usdcat, usdzip, usdchecker)
#   usdcat Conservatory.usdz -o in.usda                     # 1) 텍스트 USD로 풀기
#   EXTRA=Foo,Bar python3 Tools/strip_usda.py in.usda out.usda   # 2) 지우기
#   usdcat out.usda -o out.usdc                              # 3) 다시 이진 USD로
#   usdzip Conservatory.usdz out.usdc <텍스처들>              # 4) usdz로 묶기
#   usdchecker Conservatory.usdz                             # 5) 확인
#
# 이 방법으로 온실 모델은 오브젝트 156개를 지워 25MB → 1.6MB, 크리스마스 장식 세트는 47개를 지워 4.6MB → 1.7MB가 됐어요.
import re, json, sys, os
EXTRA=os.environ.get('EXTRA','').split(',') if os.environ.get('EXTRA') else []
HERE=os.path.dirname(os.path.abspath(__file__))
spec=json.load(open(os.path.join(os.path.dirname(HERE),'MaisonBotanique','AssetSwap.json')))
pre=tuple(spec['hidePrefix']+EXTRA); exact=set(spec['hideExact'])
lines=open(sys.argv[1]).read().split('\n')
out=[]; i=0; removed=[]
defre=re.compile(r'^\s*(def|over)\s+\w*\s*"([^"]+)"')
while i<len(lines):
    m=defre.match(lines[i])
    if m and (m.group(2).startswith(pre) or m.group(2) in exact) and not lines[i].strip().startswith('def Material') and 'Shader' not in lines[i]:
        # skip until the block's braces close
        depth=0; started=False; j=i
        while True:
            l=lines[j]
            # ignore braces inside strings
            s=re.sub(r'"[^"]*"','',l)
            depth+=s.count('{')-s.count('}')
            if '{' in s: started=True
            j+=1
            if started and depth<=0: break
        removed.append(m.group(2)); i=j; continue
    out.append(lines[i]); i+=1
open(sys.argv[2],'w').write('\n'.join(out))
print(len(removed),'removed'); print(sorted(set(r.rstrip('_0123456789') for r in removed)))
