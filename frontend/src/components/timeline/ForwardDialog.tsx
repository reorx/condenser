import { useEffect, useState } from 'react';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { toast } from 'sonner';

import { Spinner } from '@/components/Spinner';
import { Button } from '@/components/ui/button';
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Textarea } from '@/components/ui/textarea';
import { api, errorMessage } from '@/lib/api';
import { t } from '@/lib/i18n';
import { patchItem } from '@/lib/itemCaches';
import type { TimelineItem } from '@/lib/types';

interface ForwardDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  item: TimelineItem;
  /** Prefill for the comment box — the 条目评论「保存并转发」chain hands the just-saved
   *  note over. Editing it here changes only the outgoing message, never the note
   *  (which is already persisted by the time this dialog opens — iOS's rule). */
  initialComment?: string;
}

/** 转发到 app_meta.forward_channel 配置的频道。Telegram 条目：评论非空 → 文字 + t.me 链接
 *  的新消息，留空 → 原生 forward。其他信源没有「原生转发」这回事，服务端把标题和链接渲染成
 *  一条新消息，留空就是只发这条，不加评论。 */
export function ForwardDialog({ open, onOpenChange, item, initialComment }: ForwardDialogProps) {
  const [comment, setComment] = useState('');
  const isTelegram = item.source === 'telegram';
  const qc = useQueryClient();

  // Seed the box on open; a plain open (no prefill) starts empty as before.
  useEffect(() => {
    if (open) setComment(initialComment ?? '');
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open]);

  const forward = useMutation({
    mutationFn: () => api.forwardItem(item.key, comment.trim() || undefined),
    onSuccess: (res) => {
      setComment('');
      onOpenChange(false);
      const openAction = { label: t('detail:forward.open'), onClick: () => window.open(res.link, '_blank') };
      // recorded=false：消息发出去了，但服务端没能落下那行记录（依然 200 —— 重试会发
      // 第二条）。此时角标不能亮：它下一次刷新就会无声熄灭，评论也不在 /forwards 里。
      if (res.recorded === false) {
        toast.warning(t('detail:forward.sentNotRecorded'), { action: openAction });
        return;
      }
      // 服务端已经落了一行记录（schema v17）：角标立刻亮，转发列表下次打开是新的。
      // 这个 patch 只会把 false 改成 true，所以不需要回滚 —— 发送已经成功了。
      patchItem(qc, item.key, { forwarded_by_me: true });
      void qc.invalidateQueries({ queryKey: ['forwards'] });
      toast.success(res.mode === 'quote' ? t('detail:forward.sentWithCaption') : t('detail:forward.sent'), {
        action: openAction,
      });
    },
    onError: (e) => toast.error(errorMessage(e, t('detail:forward.failed'))),
  });

  return (
    <Dialog
      open={open}
      onOpenChange={(next) => {
        if (!next) {
          setComment('');
          forward.reset();
        }
        onOpenChange(next);
      }}
    >
      <DialogContent className="sm:max-w-sm">
        <DialogHeader>
          <DialogTitle>{t('detail:forward.title')}</DialogTitle>
          <DialogDescription>
            {isTelegram ? t('detail:forward.descriptionTelegram') : t('detail:forward.descriptionOther')}
          </DialogDescription>
        </DialogHeader>

        <div className="space-y-3">
          <Textarea
            value={comment}
            onChange={(e) => setComment(e.target.value)}
            placeholder={
              isTelegram ? t('detail:forward.captionPlaceholderTelegram') : t('detail:forward.captionPlaceholderOther')
            }
            autoFocus
          />
          <div className="flex justify-end gap-2">
            <Button variant="outline" onClick={() => onOpenChange(false)} disabled={forward.isPending}>
              {t('cancel')}
            </Button>
            <Button onClick={() => forward.mutate()} disabled={forward.isPending}>
              {forward.isPending ? <Spinner /> : t('detail:forward.confirm')}
            </Button>
          </div>
        </div>
      </DialogContent>
    </Dialog>
  );
}
