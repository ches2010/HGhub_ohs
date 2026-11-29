/**
 * 媒体磁盘缓存（封面图）。
 *
 * 只缓存 /img 解密后的图片：
 *   - 封面是重复请求最多的资源，收益直接；
 *   - 分片体积大且对首帧延迟敏感，同步写盘会影响播放，所以 /seg 仍直连上游。
 *
 * 索引保存在 cacheDir/media/index.json。清理与淘汰都按索引逐个删文件，
 * 不依赖 fileIo.readdirSync（目标 SDK 没有这个 API）。
 */
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';

const TAG: string = 'HGhubX';
const DEFAULT_LIMIT_MB: number = 128;
const MIN_LIMIT_MB: number = 32;
const MAX_LIMIT_MB: number = 65536;
const MAX_ITEMS: number = 3000;
const EVICT_TARGET_RATIO: number = 0.9;

export interface CacheStats {
  bytes: number;
  items: number;
  limitMb: number;
}

export interface CacheClearResult {
  clearedBytes: number;
  clearedItems: number;
  bytes: number;
  items: number;
  limitMb: number;
}

interface CacheEntry {
  url: string;
  key: string;
  size: number;
  atime: number;
}

interface CacheIndexFile {
  nextId: number;
  limitMb: number;
  entries: CacheEntry[];
}

export class MediaCache {
  private static shared: MediaCache | null = null;

  /** 由 Index.ets 在起 LocalServer 之前调用一次。 */
  static init(context: common.Context): MediaCache {
    if (MediaCache.shared === null) {
      MediaCache.shared = new MediaCache(context);
    }
    return MediaCache.shared;
  }

  static get(): MediaCache | null {
    return MediaCache.shared;
  }

  private root: string = '';
  private indexPath: string = '';
  private entries: CacheEntry[] = [];
  private nextId: number = 1;
  private limitMb: number = DEFAULT_LIMIT_MB;
  private ready: boolean = false;

  private constructor(context: common.Context) {
    this.root = context.cacheDir + '/media';
    this.indexPath = this.root + '/index.json';
    try {
      fileIo.mkdirSync(this.root, true);
      this.ready = true;
    } catch (e) {
      hilog.warn(0x0000, TAG, 'media cache dir unavailable');
    }
    this.load();
  }

  stats(): CacheStats {
    let total: number = 0;
    for (const entry of this.entries) {
      total += entry.size;
    }
    const out: CacheStats = { bytes: total, items: this.entries.length, limitMb: this.limitMb };
    return out;
  }

  /** 读命中返回解密后的字节，未命中返回 null。 */
  get(url: string): Uint8Array | null {
    if (!this.ready || url.length === 0) {
      return null;
    }
    const entry = this.find(url);
    if (entry === null) {
      return null;
    }
    const path = this.root + '/' + entry.key + '.bin';
    try {
      const stat = fileIo.statSync(path);
      if (stat.size <= 0) {
        this.drop(entry.key, false);
        this.persist();
        return null;
      }
      const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const buffer = new ArrayBuffer(stat.size);
      fileIo.readSync(file.fd, buffer);
      fileIo.closeSync(file.fd);
      entry.atime = Date.now();
      return new Uint8Array(buffer);
    } catch (e) {
      this.drop(entry.key, false);
      this.persist();
      return null;
    }
  }

  put(url: string, data: Uint8Array): void {
    if (!this.ready || url.length === 0 || data.byteLength === 0) {
      return;
    }
    if (this.find(url) !== null) {
      return;
    }
    const key = 'c' + String(this.nextId);
    this.nextId += 1;
    const path = this.root + '/' + key + '.bin';
    try {
      const buffer = new ArrayBuffer(data.byteLength);
      new Uint8Array(buffer).set(data);
      const file = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(file.fd, buffer);
      fileIo.closeSync(file.fd);
    } catch (e) {
      hilog.warn(0x0000, TAG, 'media cache write failed');
      return;
    }
    const entry: CacheEntry = { url: url, key: key, size: data.byteLength, atime: Date.now() };
    this.entries.push(entry);
    this.evictIfNeeded();
    this.persist();
  }

  setLimitMb(mb: number): CacheStats {
    const value = Math.floor(mb);
    if (value !== 0 && (value < MIN_LIMIT_MB || value > MAX_LIMIT_MB)) {
      throw new Error('缓存上限需为 0（不限）或在 32–65536 MB 之间');
    }
    this.limitMb = value;
    this.evictIfNeeded();
    this.persist();
    hilog.info(0x0000, TAG, 'media cache limit set mb=%{public}d', value);
    return this.stats();
  }

  clear(): CacheClearResult {
    let clearedBytes: number = 0;
    const clearedItems = this.entries.length;
    for (const entry of this.entries) {
      clearedBytes += entry.size;
      this.unlink(this.root + '/' + entry.key + '.bin');
    }
    this.entries = [];
    this.nextId = 1;
    this.persist();
    hilog.info(0x0000, TAG, 'media cache cleared items=%{public}d', clearedItems);
    const out: CacheClearResult = {
      clearedBytes: clearedBytes,
      clearedItems: clearedItems,
      bytes: 0,
      items: 0,
      limitMb: this.limitMb
    };
    return out;
  }

  private find(url: string): CacheEntry | null {
    for (const entry of this.entries) {
      if (entry.url === url) {
        return entry;
      }
    }
    return null;
  }

  private evictIfNeeded(): void {
    if (this.limitMb <= 0) {
      // 不限容量时只守住条目数上限
      while (this.entries.length > MAX_ITEMS) {
        this.evictOldest();
      }
      return;
    }
    const limitBytes = this.limitMb * 1024 * 1024;
    let total = 0;
    for (const entry of this.entries) {
      total += entry.size;
    }
    const target = Math.floor(limitBytes * EVICT_TARGET_RATIO);
    while ((total > limitBytes || this.entries.length > MAX_ITEMS) && this.entries.length > 0) {
      total -= this.evictOldest();
    }
    if (total > target && this.entries.length > 0) {
      hilog.info(0x0000, TAG, 'media cache over target after eviction');
    }
  }

  /** 淘汰最旧一条，返回释放的字节数。 */
  private evictOldest(): number {
    if (this.entries.length === 0) {
      return 0;
    }
    let oldest = this.entries[0];
    for (const entry of this.entries) {
      if (entry.atime < oldest.atime) {
        oldest = entry;
      }
    }
    const freed = oldest.size;
    this.drop(oldest.key, false);
    return freed;
  }

  /** 从索引移除；withFile=true 时同时删文件。 */
  private drop(key: string, withFile: boolean): void {
    const kept: CacheEntry[] = [];
    for (const entry of this.entries) {
      if (entry.key === key) {
        if (withFile) {
          this.unlink(this.root + '/' + entry.key + '.bin');
        }
      } else {
        kept.push(entry);
      }
    }
    this.entries = kept;
  }

  private unlink(path: string): void {
    try {
      fileIo.unlinkSync(path);
    } catch (e) {
      // 文件已不在，忽略
    }
  }

  private load(): void {
    if (!this.ready) {
      return;
    }
    if (!this.exists(this.indexPath)) {
      return;
    }
    try {
      const parsed = JSON.parse(this.readText(this.indexPath)) as CacheIndexFile;
      if (typeof parsed.limitMb === 'number') {
        const value = Math.floor(parsed.limitMb);
        if (value === 0 || (value >= MIN_LIMIT_MB && value <= MAX_LIMIT_MB)) {
          this.limitMb = value;
        }
      }
      if (typeof parsed.nextId === 'number' && parsed.nextId > 0) {
        this.nextId = Math.floor(parsed.nextId);
      }
      if (Array.isArray(parsed.entries)) {
        const kept: CacheEntry[] = [];
        for (const item of parsed.entries) {
          if (typeof item.url === 'string' && typeof item.key === 'string'
            && typeof item.size === 'number' && item.size > 0) {
            const entry: CacheEntry = {
              url: item.url,
              key: item.key,
              size: Math.floor(item.size),
              atime: typeof item.atime === 'number' ? item.atime : 0
            };
            kept.push(entry);
          }
        }
        this.entries = kept;
      }
    } catch (e) {
      hilog.warn(0x0000, TAG, 'media cache index unreadable, resetting');
      this.entries = [];
    }
  }

  private persist(): void {
    if (!this.ready) {
      return;
    }
    try {
      const file: CacheIndexFile = { nextId: this.nextId, limitMb: this.limitMb, entries: this.entries };
      this.writeText(this.indexPath, JSON.stringify(file));
    } catch (e) {
      hilog.warn(0x0000, TAG, 'media cache index write failed');
    }
  }

  private exists(path: string): boolean {
    try {
      fileIo.statSync(path);
      return true;
    } catch (e) {
      return false;
    }
  }

  private readText(path: string): string {
    const stat = fileIo.statSync(path);
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    const buffer = new ArrayBuffer(stat.size);
    fileIo.readSync(file.fd, buffer);
    fileIo.closeSync(file.fd);
    return new util.TextDecoder().decode(new Uint8Array(buffer));
  }

  private writeText(path: string, text: string): void {
    const encoded = new util.TextEncoder().encodeInto(text);
    const buffer = new ArrayBuffer(encoded.byteLength);
    new Uint8Array(buffer).set(encoded);
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    fileIo.writeSync(file.fd, buffer);
    fileIo.closeSync(file.fd);
  }
}
