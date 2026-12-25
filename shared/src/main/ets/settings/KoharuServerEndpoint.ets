export const COMIC_VISUAL_ROUTE_KOHARU: string = 'koharu_whole_page'

/** A server root may have a reverse proxy prefix. Credentials never belong in the URL. */
export class KoharuServerEndpoint {
  static baseUrl(value: string): string {
    const route: RegExpExecArray | null =
      /^(https?):\/\/(?:[A-Za-z0-9.-]+|\[[A-Fa-f0-9:]+\])(?::([0-9]{1,5}))?(?:\/[A-Za-z0-9._~/-]*)?$/
        .exec(value)
    if (value.length > 2048 || value !== value.trim() || route === null ||
      (route[2] !== undefined && (Number(route[2]) < 1 || Number(route[2]) > 65535)) ||
      value.split('/').some((segment: string): boolean => segment === '.' || segment === '..')) {
      throw new Error('Koharu server URL is invalid')
    }
    return value.replace(/\/+$/, '')
  }

  static validateToken(baseUrl: string, token: string): void {
    if (token.length > 8192 || (token.length > 0 &&
      (!baseUrl.startsWith('https://') || !/^[A-Za-z0-9._~+/=-]+$/.test(token)))) {
      throw new Error('Koharu requires HTTPS for bearer authentication')
    }
  }
}
