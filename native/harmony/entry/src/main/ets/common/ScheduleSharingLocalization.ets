import { AppLanguage, AppLocalization } from './AppLocalization';
import { AppLocalizationCatalog } from './AppLocalizationCatalog';

// Keep new sharing strings consistent with the calendar while the remaining
// catalog translations are added. Preserve translations that are identical to the source.
export class ScheduleSharingLocalization {
  static text(language: AppLanguage, simplified: string, english: string, traditional?: string): string {
    if (language === AppLanguage.simplifiedChinese) { return simplified; }
    if (language === AppLanguage.english) {
      const translated: string = AppLocalization.text(simplified, language, '');
      return translated === simplified ? english : translated;
    }
    const fallback: string = language === AppLanguage.traditionalChinese ? traditional ?? english : english;
    return AppLocalizationCatalog.text(simplified, language) ?? fallback;
  }
}
