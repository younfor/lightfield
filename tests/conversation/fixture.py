import json
import sys

data = json.load(sys.stdin)
if data['question'] == '第一句' and not data['source']:
    print(json.dumps({'source': {'id': 't1', 'createdAt': 5}}))
    assert data['visual']
    print(json.dumps({'answer': '答复一', 'visual': ['div',{},['第一轮插图', ['svg',{'viewBox':'0 0 80 8'},[['rect',{'width':'50','height':'4','fill':'cyan'},[]]]]]]}))
elif data['question'] == '第二句' and data['source']['id'] == 't1':
    assert data['visual']
    print(json.dumps({'answer': '答复二', 'visual': ['div',{},['第二轮插图', ['b',{},['新构图']]]]}))
elif data['question'] == '第三句' and data['quote'] == '引用' and data['source']['id'] == 't1':
    assert not data['visual']
    print(json.dumps({'answer': '答复三 <script>notExecutable()</script>'}))
else:
    raise AssertionError('unexpected turn')
