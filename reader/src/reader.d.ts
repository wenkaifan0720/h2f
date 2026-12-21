export type ReadOpts = {
  viewport: { width: number; height: number };
  boardId?: string;
  siteRoot?: string;
  fontsDir?: string;
  picsDir?: string;
  standIns?: string;
  scheme?: "light" | "dark";
  widths?: number[];
  ranges?: boolean;
  states?: boolean;
  extraCss?: string[];
  tailwind?: boolean;
  componentName?: string;
};

export declare const TEXT_PROPS: string[];
export declare function textOf(cs: unknown): Record<string, string>;
export declare function readPage(htmlPath: string, opts: ReadOpts): { page: any; messages: any };
export declare function readHtml(html: string, opts: ReadOpts): { page: any; messages: any };
export declare function readPageAsync(htmlPath: string, opts: ReadOpts): Promise<{ page: any; messages: any }>;
