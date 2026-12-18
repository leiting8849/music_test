/*
 * @name Echo 演示音源脚本
 * @version 0.1.0
 * @author Echo
 * @description 仅演示 lx 脚本的注册与解析协议，返回假直链
 */

lx.on(lx.EVENT_NAMES.request, async ({ source, action, info }) => {
  if (action !== 'musicUrl') throw new Error('不支持的 action: ' + action);
  return (
    'https://example.invalid/' +
    source +
    '/' +
    info.musicInfo.id +
    '?quality=' +
    info.type
  );
});

lx.send(lx.EVENT_NAMES.inited, {
  sources: {
    qq: { name: 'QQ音乐', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac'] },
    wy: { name: '网易云音乐', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac'] },
    kg: { name: '酷狗音乐', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac'] },
  },
});
