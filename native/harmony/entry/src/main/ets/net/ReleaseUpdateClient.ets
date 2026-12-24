import { util } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { JsonUtil } from '../common/JsonUtil';

export class ReleaseUpdate {
  readonly tag: string;
  readonly notes: string;

  constructor(tag: string, notes: string) {
    this.tag = tag;
    this.notes = notes;
  }
}

export class ReleaseUpdateParser {
  private static readonly repository: string = 'Nemoyuzx/where_to_study';
  private static readonly releaseURL: string = 'https://github.com/Nemoyuzx/where_to_study/releases/tag/';
  static readonly maximumNotesLength: number = 600;

  static isTag(tag: string): boolean {
    const match: RegExpMatchArray | null = tag.match(/^v(?:0|[1-9][0-9]{0,8})\.(?:0|[1-9][0-9]{0,8})\.(?:0|[1-9][0-9]{0,8})$/);
    return match !== null && match[0] === tag;
  }

  static isNewer(tag: string, referenceTag: string): boolean {
    if (!ReleaseUpdateParser.isTag(tag) || !ReleaseUpdateParser.isTag(referenceTag)) { return false; }
    const incoming: string[] = tag.substring(1).split('.');
    const current: string[] = referenceTag.substring(1).split('.');
    for (let i: number = 0; i < current.length; i++) {
      const delta: number = Number(incoming[i]) - Number(current[i]);
      if (delta !== 0) { return delta > 0; }
    }
    return false;
  }

  static parse(body: string): ReleaseUpdate {
    const payload: Record<string, Object> | null = JsonUtil.parseObject(body);
    if (payload === null || payload['status'] !== 'healthy' ||
      payload['repository'] !== ReleaseUpdateParser.repository) {
      throw new Error('Invalid release response');
    }
    const release: Record<string, Object> = JsonUtil.record(payload['release']);
    const tag: Object | undefined = release['tag_name'];
    if (typeof tag !== 'string' || !ReleaseUpdateParser.isTag(tag) ||
      release['html_url'] !== ReleaseUpdateParser.releaseURL + tag ||
      !ReleaseUpdateParser.isPublished(release['draft']) || !ReleaseUpdateParser.isPublished(release['prerelease'])) {
      throw new Error('Invalid release metadata');
    }
    const markdown: string = typeof release['body'] === 'string' ? release['body'] as string : '';
    const summary: string = typeof release['update_summary'] === 'string' ? release['update_summary'] as string : '';
    return new ReleaseUpdate(tag, ReleaseUpdateParser.releaseNotes(markdown, summary));
  }

  private static isPublished(value: Object | undefined): boolean {
    // The first-party release endpoint normally omits both flags.
    return value === undefined || value === false;
  }

  private static releaseNotes(body: string, summary: string): string {
    const sections: string[] = body.replace(/\r\n?/g, '\n').split(/^#{1,6}[ \t]+/m);
    for (let i: number = 1; i < sections.length; i++) {
      const endOfHeading: number = sections[i].indexOf('\n');
      if (endOfHeading < 0) { continue; }
      const heading: string = sections[i].substring(0, endOfHeading).trim();
      if (/(?:\bHarmonyOS\b|鸿蒙|鴻蒙)/i.test(heading)) {
        const notes: string = ReleaseUpdateParser.plainText(sections[i].substring(endOfHeading + 1));
        if (notes.length > 0) { return notes; }
      }
    }
    const plainSummary: string = ReleaseUpdateParser.plainText(summary);
    if (plainSummary.length > 0) { return plainSummary; }
    const withoutHeadings: string = body.replace(/\r\n?/g, '\n').replace(/^#{1,6}[ \t]+[^\n]*$/gm, '');
    for (const paragraph of withoutHeadings.split(/\n\s*\n/)) {
      const plainParagraph: string = ReleaseUpdateParser.plainText(paragraph);
      if (plainParagraph.length > 0) { return plainParagraph; }
    }
    return '';
  }

  private static plainText(markdown: string): string {
    const lines: string[] = markdown
      .replace(/<!--[^]*?-->/g, '')
      .replace(/<\s*(?:script|style)\b[^>]*>[^]*?<\/\s*(?:script|style)\s*>/gi, '')
      .split(/\r?\n/);
    const clean: string[] = [];
    for (const line of lines) {
      const text: string = line
        .replace(/^\s*[-*+]\s+/, '• ')
        .replace(/!\[[^\]]*\]\([^\n)]*\)/g, '')
        .replace(/\[[^\]]*\]\([^\n)]*(?:\/releases\/download\/|\/downloads\/|\.(?:hap|app|apk|zip|dmg|deb)\b)[^\n)]*\)/gi, '')
        .replace(/\[([^\]]+)\]\([^\n)]*\)/g, '$1')
        .replace(/<[^>]*>|https?:\/\/[^\s<>]+/gi, '')
        .replace(/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/g, ' ')
        .replace(/[`*_]/g, '')
        .trim();
      if (/[\p{L}\p{N}]/u.test(text)) { clean.push(text); }
    }
    const plain: string = clean.join('\n');
    return plain.length > ReleaseUpdateParser.maximumNotesLength ?
      Array.from(plain).slice(0, ReleaseUpdateParser.maximumNotesLength - 1).join('').trimEnd() + '…' : plain;
  }
}

export class ReleaseUpdateClient {
  static readonly endpoint: string = 'https://where-to-study.cn/api/releases/latest';
  private static readonly maximumBytes: number = 128 * 1024;
  private static readonly timeoutMs: number = 10000;

  static async fetch(): Promise<ReleaseUpdate> {
    const client: http.HttpRequest = http.createHttp();
    let timer: number = -1;
    try {
      const deadline: Promise<http.HttpResponse> = new Promise<http.HttpResponse>((resolve, reject) => {
        timer = setTimeout(() => { reject(new Error('Release request timed out')); }, ReleaseUpdateClient.timeoutMs);
      });
      const request: Promise<http.HttpResponse> = client.request(ReleaseUpdateClient.endpoint, {
        method: http.RequestMethod.GET,
        header: { 'Accept': 'application/json' },
        usingCache: false,
        connectTimeout: 5000,
        readTimeout: ReleaseUpdateClient.timeoutMs,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        maxRedirects: 0,
        maxLimit: ReleaseUpdateClient.maximumBytes
      });
      const response: http.HttpResponse = await Promise.race([request, deadline]);
      const bytes: Object | undefined = response.result;
      if (response.responseCode !== 200 || !(bytes instanceof ArrayBuffer) ||
        bytes.byteLength > ReleaseUpdateClient.maximumBytes) {
        throw new Error('Invalid release response');
      }
      const body: string = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(bytes));
      return ReleaseUpdateParser.parse(body);
    } finally {
      clearTimeout(timer);
      client.destroy();
    }
  }
}
