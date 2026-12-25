import { twice } from './twice.js';
self.onmessage = async ({ data }) => {
  const bitmap = new OffscreenCanvas(4, 4).getContext('2d') !== null;
  self.postMessage({
    value: twice(data),
    secure: self.isSecureContext,
    video: typeof VideoEncoder === 'function',
    bitmap,
  });
};
