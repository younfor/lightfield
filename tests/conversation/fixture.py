import json
import sys

data = json.load(sys.stdin)
if data['question'] == '第一句' and not data['source']:
    print(json.dumps({'source': {'id': 't1', 'createdAt': 5}}))
    print(json.dumps({'answer': '答复一'}))
elif data['question'] == '第二句' and data['source']['id'] == 't1':
    print(json.dumps({'answer': '答复二'}))
elif data['question'] == '第三句' and data['quote'] == '引用' and data['source']['id'] == 't1':
    print(json.dumps({'answer': '答复三 <script>notExecutable()</script>'}))
else:
    raise AssertionError('unexpected turn')
