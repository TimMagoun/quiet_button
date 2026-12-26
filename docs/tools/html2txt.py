import sys, re, html
from html.parser import HTMLParser

class P(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.out=[]; self.skip=0; self.in_main=0; self.main_depth=0; self.found_main=False
    def handle_starttag(self, tag, attrs):
        a=dict(attrs)
        if tag in ('script','style','noscript','svg'): self.skip+=1
        if tag in ('p','div','h1','h2','h3','h4','h5','li','tr','br','section','article','table','hr'): self.out.append('\n')
        if tag in ('h1','h2','h3','h4'): self.out.append('\n' + '#'*int(tag[1]) + ' ')
        if tag=='li': self.out.append('- ')
        if tag=='td' or tag=='th': self.out.append(' | ')
        if tag in ('main','article') or a.get('id') in ('MainContent','main-content') or (a.get('class') or '').find('page-content')>=0 or (a.get('class') or '').find('rte')>=0:
            self.main_depth+=1; self.found_main=True
    def handle_endtag(self, tag):
        if tag in ('script','style','noscript','svg') and self.skip>0: self.skip-=1
        if tag in ('p','div','h1','h2','h3','h4','li','tr','table'): self.out.append('\n')
        if tag in ('main','article') and self.main_depth>0: self.main_depth-=1
    def handle_data(self, d):
        if self.skip: return
        if self.found_main and self.main_depth==0: return
        self.out.append(d)

def to_text(path):
    s=open(path,encoding='utf-8',errors='replace').read()
    p=P(); p.feed(s)
    t=''.join(p.out)
    t=re.sub(r'[ \t]+',' ',t)
    t=re.sub(r' *\n *','\n',t)
    t=re.sub(r'\n{3,}','\n\n',t)
    return t.strip()

if __name__=='__main__':
    print(to_text(sys.argv[1]))
