Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression

$code = @'

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Net.WebSockets;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

namespace TwoGisVacancyParser
{
    public class VacancyItem
    {
        public string Title { get; set; }
        public List<string> TitlesList = new List<string>();
        public string Salary { get; set; }
        public string Company { get; set; }
        public List<string> CompaniesList = new List<string>();
        public string Address { get; set; }
        public List<string> AddressesList = new List<string>();
        public string ContactPerson { get; set; }
        public string Phone { get; set; }
        public string Email { get; set; }
        public string SourceUrl { get; set; }
        public string ParsedAt { get; set; }
        public int CardIndex { get; set; }
        public int FrameContextId { get; set; }
        public bool IsHhCandidate { get; set; }

        public VacancyItem()
        {
            CardIndex = -1;
            FrameContextId = -1;
        }
    }

    public class RunOptions
    {
        public string StartUrl { get; set; }
        public string KeywordFilter { get; set; }
        public int MaxScrolls { get; set; }
        public bool ClickCallButton { get; set; }
        public bool OnlyWithPhone { get; set; }
        public bool CollectHhRu { get; set; }
        public List<SavedCity> TargetCities { get; set; }
        public bool UseHistoryDedup { get; set; }
        public bool ShowBrowser { get; set; }
        public string ProxyServer { get; set; }
        public string OutputPath { get; set; }
        public int MaxItemsLimit { get; set; }
    }

    public static class TextUtil
    {
        public static readonly Regex PhoneRegex = new Regex(
            @"(?<!\d)(?:\+7|8)[\s\-\(\)\u00A0]*\d{3}[\s\-\(\)\u00A0]*\d{3}[\s\-\(\)\u00A0]*\d{2}[\s\-\(\)\u00A0]*\d{2}(?!\d)",
            RegexOptions.Compiled);

        public static readonly Regex TelHrefRegex = new Regex(
            @"tel:([+\d\(\)\-\s]{7,25})",
            RegexOptions.Compiled | RegexOptions.IgnoreCase);

        public static readonly Regex HhRegex = new Regex(
            @"(?:hh\.ru|headhunter|hhcdn|\bhh\b)",
            RegexOptions.Compiled | RegexOptions.IgnoreCase);

        public static string Clean(string input)
        {
            if (string.IsNullOrEmpty(input)) return "";
            string s = WebUtility.HtmlDecode(input);
            s = Regex.Replace(s, @"<[^>]+>", " ");
            s = Regex.Replace(s, @"[\u00A0\t\r\n]+", " ");
            return Regex.Replace(s, @"\s{2,}", " ").Trim();
        }

        public static bool IsHhSource(params string[] values)
        {
            foreach (string v in values)
            {
                if (!string.IsNullOrEmpty(v) && HhRegex.IsMatch(v))
                    return true;
            }
            return false;
        }

        public static string NormalizePhoneDigits(string phone)
        {
            if (string.IsNullOrEmpty(phone)) return "";
            StringBuilder sb = new StringBuilder();
            foreach (char c in phone)
            {
                if (c >= '0' && c <= '9') sb.Append(c);
            }
            string d = sb.ToString();
            if (d.Length == 11 && d.StartsWith("8")) d = "7" + d.Substring(1);
            return d;
        }

        public static List<string> ExtractAllPhones(string text)
        {
            List<string> list = new List<string>();
            HashSet<string> seen = new HashSet<string>();
            if (string.IsNullOrEmpty(text)) return list;

            foreach (Match m in TelHrefRegex.Matches(text))
            {
                string t = Clean(m.Groups[1].Value);
                string norm = NormalizePhoneDigits(t);
                if (norm.Length >= 10 && norm.Length <= 12 && seen.Add(norm))
                    list.Add(t);
            }
            foreach (Match m in PhoneRegex.Matches(text))
            {
                string t = Clean(m.Value);
                string norm = NormalizePhoneDigits(t);
                if (norm.Length >= 10 && norm.Length <= 12 && seen.Add(norm))
                    list.Add(t);
            }
            return list;
        }

        public static readonly Regex EmailRegex = new Regex(
            @"[a-zA-Z0-9_.+-]+@[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*\.[a-zA-Z]{2,}",
            RegexOptions.Compiled);

        public static readonly Regex MailtoRegex = new Regex(
            @"mailto:([a-zA-Z0-9_.+-]+@[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*\.[a-zA-Z]{2,})",
            RegexOptions.Compiled | RegexOptions.IgnoreCase);

        public static bool IsGarbageEmail(string em)
        {
            if (string.IsNullOrWhiteSpace(em)) return true;
            string low = em.Trim().ToLowerInvariant();
            if (low.EndsWith(".png") || low.EndsWith(".jpg") || low.EndsWith(".jpeg") ||
                low.EndsWith(".gif") || low.EndsWith(".svg") || low.EndsWith(".webp") ||
                low.EndsWith(".css") || low.EndsWith(".js"))
                return true;
            if (low.Contains("2gis.ru") || low.Contains("hh.ru") || low.Contains("hhcdn.ru") ||
                low.Contains("sentry.io") || low.Contains("example.com") || low.Contains("noreply@"))
                return true;
            return false;
        }

        public static string ExtractEmails(string text)
        {
            if (string.IsNullOrEmpty(text)) return "";
            List<string> list = new List<string>();
            HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (Match m in MailtoRegex.Matches(text))
            {
                string em = m.Groups[1].Value.Trim('.', ',', ';', ':', ' ', '"', '\'');
                if (!IsGarbageEmail(em) && seen.Add(em)) list.Add(em);
            }
            foreach (Match m in EmailRegex.Matches(text))
            {
                string em = m.Value.Trim('.', ',', ';', ':', ' ', '"', '\'');
                if (!IsGarbageEmail(em) && seen.Add(em)) list.Add(em);
            }
            return string.Join(", ", list.ToArray());
        }

        public static bool IsGarbageContactPerson(string name)
        {
            if (string.IsNullOrWhiteSpace(name)) return true;
            string s = Clean(name);
            if (s.Length < 2 || s.Length > 90) return true;
            return Regex.IsMatch(s,
                @"(показать|контакт|телефон|номер|позвонить|отклик|войти|регистр|2gis|headhunter|hh\.ru|ваканс|зарплат|руб|₽|улиц|проспект|шоссе|переул)",
                RegexOptions.IgnoreCase);
        }

        public static string BuildCardKey(string title, string company, string address)
        {
            return (Clean(title) + "|" + Clean(company) + "|" + Clean(address)).ToLowerInvariant();
        }

        public static string MergeCommaTokens(string existingStr, string incomingStr)
        {
            if (string.IsNullOrWhiteSpace(incomingStr)) return existingStr ?? "";
            if (string.IsNullOrWhiteSpace(existingStr)) return incomingStr;

            List<string> list = new List<string>();
            foreach (string raw in (existingStr + "," + incomingStr).Split(new char[] { ',' }, StringSplitOptions.RemoveEmptyEntries))
            {
                string t = Clean(raw);
                if (string.IsNullOrEmpty(t)) continue;
                bool exists = false;
                for (int i = 0; i < list.Count; i++)
                {
                    if (list[i].Equals(t, StringComparison.OrdinalIgnoreCase)) { exists = true; break; }
                }
                if (!exists) list.Add(t);
            }
            return string.Join(", ", list.ToArray());
        }

        private static bool AddUniqueToList(List<string> list, string value)
        {
            if (string.IsNullOrWhiteSpace(value)) return false;
            string v = Clean(value);
            if (string.IsNullOrEmpty(v)) return false;
            foreach (string existing in list)
            {
                if (existing.Equals(v, StringComparison.OrdinalIgnoreCase))
                    return false;
            }
            list.Add(v);
            return true;
        }

        public static void MergeIntoExisting(VacancyItem target, VacancyItem incoming)
        {
            if (AddUniqueToList(target.TitlesList, incoming.Title))
                target.Title = string.Join(", ", target.TitlesList.ToArray());

            if (string.IsNullOrWhiteSpace(target.Salary) && !string.IsNullOrWhiteSpace(incoming.Salary))
                target.Salary = incoming.Salary;
            else if (!string.IsNullOrWhiteSpace(incoming.Salary) &&
                     !target.Salary.Equals(incoming.Salary, StringComparison.OrdinalIgnoreCase) &&
                     !target.Salary.Contains(incoming.Salary))
                target.Salary = MergeCommaTokens(target.Salary, incoming.Salary);

            if (AddUniqueToList(target.CompaniesList, incoming.Company))
                target.Company = string.Join(" | ", target.CompaniesList.ToArray());

            // Склеиваем новые адреса через "; ", не теряя запятые внутри самого адреса
            if (AddUniqueToList(target.AddressesList, incoming.Address))
                target.Address = string.Join("; ", target.AddressesList.ToArray());

            if (string.IsNullOrWhiteSpace(target.Phone) && !string.IsNullOrWhiteSpace(incoming.Phone))
                target.Phone = incoming.Phone;

            target.ParsedAt = incoming.ParsedAt;
        }
    }

    public class SavedCity
    {
        public string Name { get; set; }
        public string Url { get; set; }
        public override string ToString()
        {
            return Name;
        }
    }

    public static class SavedCitiesStore
    {
        private static readonly object SyncLock = new object();
        public static readonly List<SavedCity> Cities = new List<SavedCity>();

        public static string FilePath
        {
            get
            {
                string dir = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "TwoGisVacancyParser");
                if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
                return Path.Combine(dir, "saved_cities_v12.txt");
            }
        }

        public static void Load()
        {
            lock (SyncLock)
            {
                Cities.Clear();
                if (File.Exists(FilePath))
                {
                    try
                    {
                        foreach (string line in File.ReadAllLines(FilePath, Encoding.UTF8))
                        {
                            if (string.IsNullOrWhiteSpace(line)) continue;
                            string[] parts = line.Split('\t');
                            if (parts.Length >= 2)
                            {
                                string name = parts[0].Trim();
                                string url = parts[1].Trim();
                                if (!string.IsNullOrEmpty(name) && !string.IsNullOrEmpty(url))
                                    Cities.Add(new SavedCity { Name = name, Url = url });
                            }
                        }
                    }
                    catch { }
                }

                if (Cities.Count == 0)
                {
                    Cities.Add(new SavedCity { Name = "Москва", Url = "https://2gis.ru/moscow/vacancies" });
                    Cities.Add(new SavedCity { Name = "Санкт-Петербург", Url = "https://2gis.ru/spb/vacancies" });
                    Cities.Add(new SavedCity { Name = "Новосибирск", Url = "https://2gis.ru/novosibirsk/vacancies" });
                    Cities.Add(new SavedCity { Name = "Екатеринбург", Url = "https://2gis.ru/ekaterinburg/vacancies" });
                    Cities.Add(new SavedCity { Name = "Казань", Url = "https://2gis.ru/kazan/vacancies" });
                    Cities.Add(new SavedCity { Name = "Нижний Новгород", Url = "https://2gis.ru/nizhnynovgorod/vacancies" });
                    Cities.Add(new SavedCity { Name = "Челябинск", Url = "https://2gis.ru/chelyabinsk/vacancies" });
                    Cities.Add(new SavedCity { Name = "Красноярск", Url = "https://2gis.ru/krasnoyarsk/vacancies" });
                    Cities.Add(new SavedCity { Name = "Самара", Url = "https://2gis.ru/samara/vacancies" });
                    Cities.Add(new SavedCity { Name = "Уфа", Url = "https://2gis.ru/ufa/vacancies" });
                    Cities.Add(new SavedCity { Name = "Ростов-на-Дону", Url = "https://2gis.ru/rostov/vacancies" });
                    Cities.Add(new SavedCity { Name = "Омск", Url = "https://2gis.ru/omsk/vacancies" });
                    Cities.Add(new SavedCity { Name = "Краснодар", Url = "https://2gis.ru/krasnodar/vacancies" });
                    Cities.Add(new SavedCity { Name = "Воронеж", Url = "https://2gis.ru/voronezh/vacancies" });
                    Cities.Add(new SavedCity { Name = "Пермь", Url = "https://2gis.ru/perm/vacancies" });
                    Cities.Add(new SavedCity { Name = "Волгоград", Url = "https://2gis.ru/volgograd/vacancies" });
                    Cities.Add(new SavedCity { Name = "Московская область", Url = "https://2gis.ru/moscow_region/vacancies?m=38.362948%2C55.529208%2F7.47" });
                    Cities.Add(new SavedCity { Name = "Ленинградская область", Url = "https://2gis.ru/spb/vacancies?m=30.315868%2C59.939095%2F7.5" });
                    SaveLocked();
                }
            }
        }

        public static void AddOrUpdate(string name, string url)
        {
            name = (name ?? "").Trim();
            url = (url ?? "").Trim();
            if (string.IsNullOrEmpty(name) || string.IsNullOrEmpty(url)) return;

            lock (SyncLock)
            {
                bool found = false;
                foreach (var c in Cities)
                {
                    if (c.Name.Equals(name, StringComparison.OrdinalIgnoreCase) ||
                        c.Url.Equals(url, StringComparison.OrdinalIgnoreCase))
                    {
                        c.Name = name;
                        c.Url = url;
                        found = true;
                        break;
                    }
                }
                if (!found) Cities.Add(new SavedCity { Name = name, Url = url });
                SaveLocked();
            }
        }

        public static void Remove(string name)
        {
            lock (SyncLock)
            {
                Cities.RemoveAll(c => c.Name.Equals(name, StringComparison.OrdinalIgnoreCase));
                SaveLocked();
            }
        }

        public static string GuessCityName(string url)
        {
            try
            {
                Uri u = new Uri(url);
                string[] segs = u.AbsolutePath.Trim('/').Split('/');
                if (segs.Length > 0 && !string.IsNullOrEmpty(segs[0]))
                    return segs[0];
            }
            catch { }
            return "Город";
        }

        private static void SaveLocked()
        {
            try
            {
                List<string> lines = new List<string>();
                foreach (var c in Cities)
                    lines.Add(c.Name + "\t" + c.Url);
                File.WriteAllLines(FilePath, lines, new UTF8Encoding(false));
            }
            catch { }
        }
    }

    public static class HistoryStore
    {
        private static readonly object SyncLock = new object();
        private static readonly HashSet<string> SeenKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        private static readonly HashSet<string> SeenPhones = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        public static string FilePath
        {
            get
            {
                string dir = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "TwoGisVacancyParser");
                if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
                return Path.Combine(dir, "history_seen_v3.txt");
            }
        }

        public static int KeyCount { get { lock (SyncLock) { return SeenKeys.Count; } } }
        public static int PhoneCount { get { lock (SyncLock) { return SeenPhones.Count; } } }

        public static void Load()
        {
            lock (SyncLock)
            {
                SeenKeys.Clear();
                SeenPhones.Clear();
                if (!File.Exists(FilePath)) return;
                try
                {
                    foreach (string line in File.ReadAllLines(FilePath, Encoding.UTF8))
                    {
                        if (string.IsNullOrWhiteSpace(line)) continue;
                        if (line.StartsWith("K\t", StringComparison.Ordinal))
                            SeenKeys.Add(line.Substring(2).Trim());
                        else if (line.StartsWith("P\t", StringComparison.Ordinal))
                            SeenPhones.Add(line.Substring(2).Trim());
                    }
                }
                catch { }
            }
        }

        public static bool IsKeySeen(string key)
        {
            if (string.IsNullOrWhiteSpace(key)) return false;
            lock (SyncLock) { return SeenKeys.Contains(key.Trim()); }
        }

        public static bool IsAnyPhoneSeen(string phonesStr)
        {
            if (string.IsNullOrWhiteSpace(phonesStr)) return false;
            lock (SyncLock)
            {
                foreach (string p in phonesStr.Split(','))
                {
                    string norm = TextUtil.NormalizePhoneDigits(p);
                    if (norm.Length >= 10 && SeenPhones.Contains(norm))
                        return true;
                }
            }
            return false;
        }

        public static void Record(string key, string phonesStr)
        {
            lock (SyncLock)
            {
                List<string> lines = new List<string>();
                if (!string.IsNullOrWhiteSpace(key) && SeenKeys.Add(key.Trim()))
                    lines.Add("K\t" + key.Trim());

                if (!string.IsNullOrWhiteSpace(phonesStr))
                {
                    foreach (string p in phonesStr.Split(','))
                    {
                        string norm = TextUtil.NormalizePhoneDigits(p);
                        if (norm.Length >= 10 && SeenPhones.Add(norm))
                            lines.Add("P\t" + norm);
                    }
                }

                if (lines.Count > 0)
                {
                    try { File.AppendAllLines(FilePath, lines, new UTF8Encoding(false)); } catch { }
                }
            }
        }

        public static void ClearAll()
        {
            lock (SyncLock)
            {
                SeenKeys.Clear();
                SeenPhones.Clear();
                try { if (File.Exists(FilePath)) File.Delete(FilePath); } catch { }
            }
        }
    }

    public static class XlsxExporter
    {
        private static readonly object WriteLock = new object();

        private static string XmlEscape(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            StringBuilder sb = new StringBuilder(s.Length);
            foreach (char ch in s)
            {
                if (ch == '\t' || ch == '\n' || ch == '\r' || ch >= 0x20)
                {
                    if (ch == '&') sb.Append("&amp;");
                    else if (ch == '<') sb.Append("&lt;");
                    else if (ch == '>') sb.Append("&gt;");
                    else if (ch == '"') sb.Append("&quot;");
                    else if (ch == '\'') sb.Append("&apos;");
                    else sb.Append(ch);
                }
            }
            return sb.ToString();
        }

        private static string ColLetter(int col1Based)
        {
            int n = col1Based;
            string name = "";
            while (n > 0)
            {
                int mod = (n - 1) % 26;
                name = Convert.ToChar(65 + mod) + name;
                n = (n - mod) / 26;
            }
            return name;
        }

        public static void Save(List<VacancyItem> items, string targetPath, string sheetName = "2ГИС Вакансии")
        {
            lock (WriteLock)
            {
                string full = Path.GetFullPath(targetPath);
                string dir = Path.GetDirectoryName(full);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                    Directory.CreateDirectory(dir);

                string tmp = full + ".tmp";
                WriteCore(items, tmp, sheetName);
                try
                {
                    if (File.Exists(full)) File.Delete(full);
                    File.Move(tmp, full);
                }
                catch
                {
                    string fallback = Path.Combine(dir,
                        Path.GetFileNameWithoutExtension(full) + "_" + DateTime.Now.ToString("HHmmss") + ".xlsx");
                    try { File.Move(tmp, fallback); } catch { }
                }
            }
        }

        private static void WriteCore(List<VacancyItem> items, string path, string sheetName)
        {
            if (File.Exists(path)) File.Delete(path);

            bool isHhSheet = string.Equals(sheetName, "HH.ru", StringComparison.OrdinalIgnoreCase);
            string[] headers = isHhSheet
                ? new string[]
                {
                    "№", "Название должности", "Зарплата",
                    "Название компании", "Адрес", "Контактное лицо",
                    "Телефон", "Email", "Ссылка", "Дата сбора"
                }
                : new string[]
                {
                    "№", "Название должности", "Зарплата",
                    "Название компании", "Адрес", "Телефон",
                    "Ссылка", "Дата сбора"
                };
            int[] widths = isHhSheet
                ? new int[] { 7, 42, 26, 34, 40, 26, 22, 30, 48, 20 }
                : new int[] { 7, 46, 30, 38, 54, 24, 48, 20 };

            using (FileStream fs = new FileStream(path, FileMode.Create, FileAccess.Write))
            using (ZipArchive zip = new ZipArchive(fs, ZipArchiveMode.Create))
            {
                AddZipText(zip, "[Content_Types].xml",
@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<Types xmlns=""http://schemas.openxmlformats.org/package/2006/content-types"">
  <Default Extension=""rels"" ContentType=""application/vnd.openxmlformats-package.relationships+xml""/>
  <Default Extension=""xml"" ContentType=""application/xml""/>
  <Override PartName=""/xl/workbook.xml"" ContentType=""application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml""/>
  <Override PartName=""/xl/worksheets/sheet1.xml"" ContentType=""application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml""/>
  <Override PartName=""/xl/styles.xml"" ContentType=""application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml""/>
</Types>");

                AddZipText(zip, "_rels/.rels",
@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<Relationships xmlns=""http://schemas.openxmlformats.org/package/2006/relationships"">
  <Relationship Id=""rId1"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"" Target=""xl/workbook.xml""/>
</Relationships>");

                AddZipText(zip, "xl/workbook.xml",
@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<workbook xmlns=""http://schemas.openxmlformats.org/spreadsheetml/2006/main"" xmlns:r=""http://schemas.openxmlformats.org/officeDocument/2006/relationships"">
  <sheets><sheet name=""2ГИС Вакансии"" sheetId=""1"" r:id=""rId1""/></sheets>
</workbook>");

                AddZipText(zip, "xl/_rels/workbook.xml.rels",
@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<Relationships xmlns=""http://schemas.openxmlformats.org/package/2006/relationships"">
  <Relationship Id=""rId1"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet"" Target=""worksheets/sheet1.xml""/>
  <Relationship Id=""rId2"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles"" Target=""styles.xml""/>
</Relationships>");

                AddZipText(zip, "xl/styles.xml",
@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<styleSheet xmlns=""http://schemas.openxmlformats.org/spreadsheetml/2006/main"">
  <fonts count=""3"">
    <font><sz val=""11""/><color rgb=""FF111111""/><name val=""Calibri""/></font>
    <font><b/><sz val=""11""/><color rgb=""FFFFFFFF""/><name val=""Calibri""/></font>
    <font><u/><sz val=""11""/><color rgb=""FF0563C1""/><name val=""Calibri""/></font>
  </fonts>
  <fills count=""3"">
    <fill><patternFill patternType=""none""/></fill>
    <fill><patternFill patternType=""gray125""/></fill>
    <fill><patternFill patternType=""solid""><fgColor rgb=""FF1E7E34""/><bgColor indexed=""64""/></patternFill></fill>
  </fills>
  <borders count=""2"">
    <border><left/><right/><top/><bottom/><diagonal/></border>
    <border>
      <left style=""thin""><color rgb=""FFD9D9D9""/></left>
      <right style=""thin""><color rgb=""FFD9D9D9""/></right>
      <top style=""thin""><color rgb=""FFD9D9D9""/></top>
      <bottom style=""thin""><color rgb=""FFD9D9D9""/></bottom>
      <diagonal/>
    </border>
  </borders>
  <cellStyleXfs count=""1""><xf numFmtId=""0"" fontId=""0"" fillId=""0"" borderId=""0""/></cellStyleXfs>
  <cellXfs count=""3"">
    <xf numFmtId=""0"" fontId=""0"" fillId=""0"" borderId=""1"" xfId=""0"" applyFont=""1"" applyBorder=""1"" applyAlignment=""1""><alignment vertical=""center"" wrapText=""1""/></xf>
    <xf numFmtId=""0"" fontId=""1"" fillId=""2"" borderId=""1"" xfId=""0"" applyFont=""1"" applyFill=""1"" applyBorder=""1"" applyAlignment=""1""><alignment horizontal=""center"" vertical=""center"" wrapText=""1""/></xf>
    <xf numFmtId=""0"" fontId=""2"" fillId=""0"" borderId=""1"" xfId=""0"" applyFont=""1"" applyBorder=""1"" applyAlignment=""1""><alignment vertical=""center""/></xf>
  </cellXfs>
</styleSheet>");

                StringBuilder sb = new StringBuilder();
                sb.Append(@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>");
                sb.Append(@"<worksheet xmlns=""http://schemas.openxmlformats.org/spreadsheetml/2006/main"">");
                sb.Append(@"<sheetViews><sheetView tabSelected=""1"" workbookViewId=""0""><pane ySplit=""1"" topLeftCell=""A2"" activePane=""bottomLeft"" state=""frozen""/></sheetView></sheetViews>");
                sb.Append(@"<cols>");
                for (int i = 0; i < widths.Length; i++)
                    sb.AppendFormat(@"<col min=""{0}"" max=""{0}"" width=""{1}"" customWidth=""1""/>", i + 1, widths[i]);
                sb.Append(@"</cols><sheetData>");

                sb.Append(@"<row r=""1"" ht=""26"" customHeight=""1"">");
                for (int c = 0; c < headers.Length; c++)
                    sb.AppendFormat(@"<c r=""{0}1"" s=""1"" t=""inlineStr""><is><t>{1}</t></is></c>", ColLetter(c + 1), XmlEscape(headers[c]));
                sb.Append(@"</row>");

                for (int r = 0; r < items.Count; r++)
                {
                    int rowNum = r + 2;
                    VacancyItem it = items[r];
                    string[] vals = isHhSheet
                        ? new string[]
                        {
                            (r + 1).ToString(), it.Title ?? "", it.Salary ?? "",
                            it.Company ?? "", it.Address ?? "", it.ContactPerson ?? "",
                            it.Phone ?? "", it.Email ?? "", it.SourceUrl ?? "", it.ParsedAt ?? ""
                        }
                        : new string[]
                        {
                            (r + 1).ToString(), it.Title ?? "", it.Salary ?? "",
                            it.Company ?? "", it.Address ?? "", it.Phone ?? "",
                            it.SourceUrl ?? "", it.ParsedAt ?? ""
                        };
                    sb.AppendFormat(@"<row r=""{0}"" ht=""22"" customHeight=""1"">", rowNum);
                    for (int c = 0; c < vals.Length; c++)
                    {
                        int linkCol = isHhSheet ? 8 : 6;
                        int style = (c == linkCol) ? 2 : 0;
                        sb.AppendFormat(@"<c r=""{0}{1}"" s=""{2}"" t=""inlineStr""><is><t>{3}</t></is></c>",
                            ColLetter(c + 1), rowNum, style, XmlEscape(vals[c]));
                    }
                    sb.Append(@"</row>");
                }

                sb.Append(@"</sheetData>");
                sb.AppendFormat(@"<autoFilter ref=""A1:H{0}""/>", Math.Max(1, items.Count + 1));
                sb.Append(@"</worksheet>");

                AddZipText(zip, "xl/worksheets/sheet1.xml", sb.ToString());
            }
        }

        private static void AddZipText(ZipArchive zip, string entryName, string content)
        {
            ZipArchiveEntry e = zip.CreateEntry(entryName, CompressionLevel.Optimal);
            using (StreamWriter sw = new StreamWriter(e.Open(), new UTF8Encoding(false)))
                sw.Write(content);
        }
    }

    public class CdpTab : IDisposable
    {
        private ClientWebSocket ws;
        private string wsUrl;
        private int cmdId = 1;
        private readonly object wsLock = new object();

        public bool IsConnected { get { return ws != null && ws.State == WebSocketState.Open; } }

        public bool Connect(string url)
        {
            wsUrl = url;
            try
            {
                if (ws != null) { try { ws.Dispose(); } catch { } }
                ws = new ClientWebSocket();
                using (CancellationTokenSource cts = new CancellationTokenSource(6000))
                {
                    ws.ConnectAsync(new Uri(url), cts.Token).GetAwaiter().GetResult();
                }

                SendRaw("Page.enable", "{}");
                SendRaw("Runtime.enable", "{}");
                SendRaw("Page.addScriptToEvaluateOnNewDocument", "{\"source\":\"Object.defineProperty(navigator, 'webdriver', {get: () => undefined});\"}");
                return true;
            }
            catch
            {
                return false;
            }
        }

        private static string EscapeJson(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            return s.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", "\\r").Replace("\n", "\\n").Replace("\t", "\\t");
        }

        private static string UnescapeJson(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            StringBuilder sb = new StringBuilder(s.Length);
            for (int i = 0; i < s.Length; i++)
            {
                char c = s[i];
                if (c == '\\' && i + 1 < s.Length)
                {
                    char n = s[++i];
                    if (n == 'n') sb.Append('\n');
                    else if (n == 'r') sb.Append('\r');
                    else if (n == 't') sb.Append('\t');
                    else if (n == '"') sb.Append('"');
                    else if (n == '\\') sb.Append('\\');
                    else if (n == '/') sb.Append('/');
                    else if (n == 'u' && i + 4 < s.Length)
                    {
                        int code;
                        if (int.TryParse(s.Substring(i + 1, 4), NumberStyles.HexNumber, null, out code))
                        {
                            sb.Append((char)code);
                            i += 4;
                        }
                    }
                    else sb.Append(n);
                }
                else sb.Append(c);
            }
            return sb.ToString();
        }

        private static string ExtractValue(string raw)
        {
            if (string.IsNullOrEmpty(raw)) return "";
            int idxRes = raw.IndexOf("\"result\"", StringComparison.Ordinal);
            if (idxRes < 0) return "";
            string marker = "\"value\":\"";
            int idxVal = raw.IndexOf(marker, idxRes, StringComparison.Ordinal);
            if (idxVal < 0)
            {
                marker = "\"value\": \"";
                idxVal = raw.IndexOf(marker, idxRes, StringComparison.Ordinal);
            }
            if (idxVal < 0) return "";

            int start = idxVal + marker.Length;
            StringBuilder sb = new StringBuilder();
            for (int i = start; i < raw.Length; i++)
            {
                char c = raw[i];
                if (c == '\\' && i + 1 < raw.Length) { sb.Append(c); sb.Append(raw[++i]); }
                else if (c == '"') break;
                else sb.Append(c);
            }
            return UnescapeJson(sb.ToString());
        }

        public string SendRaw(string method, string paramsJson)
        {
            lock (wsLock)
            {
                if (!IsConnected && !string.IsNullOrEmpty(wsUrl))
                    Connect(wsUrl);
                if (!IsConnected) return "";

                try
                {
                    int id = cmdId++;
                    string msg = string.Format("{{\"id\":{0},\"method\":\"{1}\",\"params\":{2}}}", id, method, paramsJson);
                    byte[] payload = Encoding.UTF8.GetBytes(msg);
                    if (!ws.SendAsync(new ArraySegment<byte>(payload), WebSocketMessageType.Text, true, CancellationToken.None).Wait(6000))
                    {
                        DisposeWs();
                        return "";
                    }

                    byte[] buf = new byte[65536];
                    DateTime deadline = DateTime.Now.AddSeconds(10);
                    while (DateTime.Now < deadline)
                    {
                        StringBuilder sb = new StringBuilder();
                        WebSocketReceiveResult res;
                        do
                        {
                            var recv = ws.ReceiveAsync(new ArraySegment<byte>(buf), CancellationToken.None);
                            if (!recv.Wait(8000)) { DisposeWs(); return ""; }
                            res = recv.Result;
                            sb.Append(Encoding.UTF8.GetString(buf, 0, res.Count));
                        } while (!res.EndOfMessage);

                        string reply = sb.ToString();
                        if (reply.Contains("\"id\":" + id + ",") || reply.Contains("\"id\":" + id + "}"))
                            return reply;
                    }
                }
                catch { DisposeWs(); }
                return "";
            }
        }

        public string EvalJs(string js, int contextId = 0)
        {
            string p = contextId > 0
                ? string.Format("{{\"expression\":\"{0}\",\"contextId\":{1},\"returnByValue\":true}}", EscapeJson(js), contextId)
                : string.Format("{{\"expression\":\"{0}\",\"returnByValue\":true}}", EscapeJson(js));
            string raw = SendRaw("Runtime.evaluate", p);
            return ExtractValue(raw);
        }

        public void PressEscape()
        {
            SendRaw("Input.dispatchKeyEvent", "{\"type\":\"keyDown\",\"key\":\"Escape\",\"code\":\"Escape\",\"windowsVirtualKeyCode\":27}");
            SendRaw("Input.dispatchKeyEvent", "{\"type\":\"keyUp\",\"key\":\"Escape\",\"code\":\"Escape\",\"windowsVirtualKeyCode\":27}");
        }

        public int FindVacanciesFrameContext(Action<string> log)
        {
            string mainCheck = EvalJs("(function(){var t=document.body?(document.body.innerText||''):''; return /позвонить|смотреть на сайте/i.test(t) ? 'YES' : 'NO';})()", 0);
            if (mainCheck == "YES")
                return 0;

            string treeJson = SendRaw("Page.getFrameTree", "{}");
            if (string.IsNullOrEmpty(treeJson)) return -1;

            MatchCollection frames = Regex.Matches(treeJson, @"""frame""\s*:\s*\{[^}]*?""id""\s*:\s*""([^""]+)""");
            foreach (Match m in frames)
            {
                string frameId = m.Groups[1].Value;
                string worldRes = SendRaw("Page.createIsolatedWorld",
                    string.Format("{{\"frameId\":\"{0}\",\"worldName\":\"dg_vac_parser\",\"grantUniveralAccess\":true}}", EscapeJson(frameId)));
                Match mCtx = Regex.Match(worldRes, @"""executionContextId""\s*:\s*(\d+)");
                if (!mCtx.Success) continue;

                int ctxId;
                if (!int.TryParse(mCtx.Groups[1].Value, out ctxId)) continue;

                string chk = EvalJs("(function(){var t=document.body?(document.body.innerText||''):''; return /позвонить|смотреть на сайте/i.test(t) ? 'YES' : 'NO';})()", ctxId);
                if (chk == "YES")
                {
                    if (log != null) log("Найдена панель вакансий внутри фрейма (contextId=" + ctxId + ").");
                    return ctxId;
                }
            }
            return -1;
        }

        public void Navigate(string url)
        {
            SendRaw("Page.navigate", string.Format("{{\"url\":\"{0}\"}}", EscapeJson(url)));
        }

        private void DisposeWs()
        {
            try { if (ws != null) ws.Dispose(); } catch { }
            ws = null;
        }

        public void Dispose() { lock (wsLock) { DisposeWs(); } }
    }

    public class BrowserEngine : IDisposable
    {
        private Process proc;
        private int port;
        public CdpTab PrimaryTab { get; private set; }

        public static string ProfileDir
        {
            get
            {
                string dir = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "TwoGisVacancyParser", "Profile");
                if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
                return dir;
            }
        }

        public static string FindBrowser()
        {
            string[] paths = new string[]
            {
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"Google\Chrome\Application\chrome.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), @"Google\Chrome\Application\chrome.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Google\Chrome\Application\chrome.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), @"Microsoft\Edge\Application\msedge.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"Microsoft\Edge\Application\msedge.exe")
            };
            foreach (string p in paths)
            {
                if (!string.IsNullOrEmpty(p) && File.Exists(p)) return p;
            }
            return "";
        }

        public static Process LaunchVisibleBrowser(string proxyServer, string url)
        {
            string exe = FindBrowser();
            if (string.IsNullOrEmpty(exe)) return null;
            string proxyArg = string.IsNullOrWhiteSpace(proxyServer)
                ? ""
                : string.Format(" --proxy-server=\"{0}\" --proxy-bypass-list=\"<-loopback>\"", proxyServer.Trim());

            string args = string.Format("--no-first-run --no-default-browser-check --user-data-dir=\"{0}\"{1} \"{2}\"",
                ProfileDir, proxyArg, url);
            return Process.Start(new ProcessStartInfo { FileName = exe, Arguments = args, UseShellExecute = false });
        }

        public bool Start(string proxyServer, bool showBrowser, Action<string> log)
        {
            string exe = FindBrowser();
            if (string.IsNullOrEmpty(exe))
            {
                log("Chrome или Edge не найден на компьютере.");
                return false;
            }

            port = 19800 + new Random().Next(10, 350);
            string ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36";
            string proxyArg = "";
            if (!string.IsNullOrWhiteSpace(proxyServer))
            {
                proxyArg = string.Format(" --proxy-server=\"{0}\" --proxy-bypass-list=\"<-loopback>\"", proxyServer.Trim());
                log("Используется прокси: " + proxyServer.Trim());
            }

            // Удаляем старые файлы блокировки профиля, если браузер был завершён принудительно
            try
            {
                foreach (string lk in new string[] { "SingletonLock", "SingletonCookie", "SingletonSocket" })
                {
                    string lkPath = Path.Combine(ProfileDir, lk);
                    if (File.Exists(lkPath)) File.Delete(lkPath);
                }
            }
            catch { }

            string headlessArg = showBrowser ? "" : "--window-position=-32000,-32000 ";
            string args = string.Format(
                "{4}--no-first-run --no-default-browser-check --disable-popup-blocking --disable-blink-features=AutomationControlled --user-agent=\"{2}\" --window-size=1366,900 --remote-debugging-port={0} --remote-allow-origins=* --user-data-dir=\"{1}\"{3} about:blank",
                port, ProfileDir, ua, proxyArg, headlessArg);

            proc = Process.Start(new ProcessStartInfo
            {
                FileName = exe,
                Arguments = args,
                UseShellExecute = false,
                CreateNoWindow = false,
                WindowStyle = showBrowser ? ProcessWindowStyle.Normal : ProcessWindowStyle.Minimized
            });

            string wsUrl = WaitForWs(port, 12.0);
            if (string.IsNullOrEmpty(wsUrl))
            {
                log("Не удалось подключиться к браузеру. Закройте окно браузера профиля перед запуском парсинга.");
                Stop();
                return false;
            }

            PrimaryTab = new CdpTab();
            if (!PrimaryTab.Connect(wsUrl))
            {
                log("Не удалось подключиться к вкладке браузера.");
                Stop();
                return false;
            }
            log("Запущен браузер: " + Path.GetFileName(exe));
            return true;
        }

        public CdpTab CreateTab()
        {
            foreach (string method in new string[] { "PUT", "GET" })
            {
                try
                {
                    HttpWebRequest req = (HttpWebRequest)WebRequest.Create(string.Format("http://127.0.0.1:{0}/json/new?about:blank", port));
                    req.Method = method;
                    req.ContentLength = 0;
                    req.Timeout = 3000;
                    using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                    using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                    {
                        Match m = Regex.Match(sr.ReadToEnd(), @"""webSocketDebuggerUrl""\s*:\s*""([^""]+)""");
                        if (m.Success)
                        {
                            CdpTab t = new CdpTab();
                            if (t.Connect(m.Groups[1].Value)) return t;
                        }
                    }
                }
                catch { }
            }
            return null;
        }

        private static string WaitForWs(int p, double sec)
        {
            DateTime start = DateTime.Now;
            while ((DateTime.Now - start).TotalSeconds < sec)
            {
                Thread.Sleep(150);
                try
                {
                    HttpWebRequest req = (HttpWebRequest)WebRequest.Create(string.Format("http://127.0.0.1:{0}/json/list", p));
                    req.Timeout = 1500;
                    using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                    using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                    {
                        Match m = Regex.Match(sr.ReadToEnd(), @"""webSocketDebuggerUrl""\s*:\s*""([^""]+)""");
                        if (m.Success) return m.Groups[1].Value;
                    }
                }
                catch { }
            }
            return "";
        }

        public void Stop()
        {
            try { if (PrimaryTab != null) { PrimaryTab.Dispose(); PrimaryTab = null; } } catch { }
            try
            {
                if (proc != null && !proc.HasExited)
                {
                    proc.Kill();
                    proc.Dispose();
                    proc = null;
                }
            }
            catch { }
        }

        public void Dispose() { Stop(); }
    }

    public static class HhContactScraper
    {
        public static string ResolveHhUrlFromTwoGisCard(CdpTab tab, int ctxId, int cardIdx, Action<string> log)
        {
            if (tab == null || cardIdx < 0) return "";
            try
            {
                // Перехватываем window.open и клики по ссылкам на hh.ru, чтобы получить реальный URL без открытия лишнего окна
                tab.EvalJs(@"
(function(){
  if (!window.__dg_orig_open) {
    window.__dg_orig_open = window.open;
    window.__dg_last_hh_url = '';
    window.open = function(url, target, features){
      if (url && /hh\.ru|headhunter/i.test(String(url))) {
        window.__dg_last_hh_url = String(url);
        return null;
      }
      try { return window.__dg_orig_open.apply(this, arguments); } catch(e) { return null; }
    };
  }
  window.__dg_last_hh_url = '';
})()", ctxId);

                string clickRes = tab.EvalJs(string.Format(@"
(function(){{
  var c = window.__dg_cards && window.__dg_cards[{0}];
  var b = window.__dg_btns && window.__dg_btns[{0}];
  var target = null;
  if (c) {{
    var links = c.querySelectorAll('a[href]');
    for (var i = 0; i < links.length; i++) {{
      var h = links[i].getAttribute('href') || '';
      if (/hh\.ru|headhunter/i.test(h)) {{ return links[i].href || h; }}
    }}
  }}
  if (b) {{
    var tag = (b.tagName || '').toLowerCase();
    if (tag === 'a' && b.href && /hh\.ru|headhunter/i.test(b.href)) return b.href;
    target = b;
  }} else if (c) {{
    target = c.querySelector('a, button, [role=""button""]');
  }}
  if (!target) return '';
  try {{ target.scrollIntoView({{block: 'center'}}); }} catch(e) {{}}
  try {{ target.click(); }} catch(e) {{}}
  return '__CLICKED__';
}})()", cardIdx), ctxId) ?? "";

                if (!string.IsNullOrEmpty(clickRes) && clickRes != "__CLICKED__")
                    return clickRes.Trim();

                DateTime deadline = DateTime.Now.AddSeconds(2.5);
                while (DateTime.Now < deadline)
                {
                    Thread.Sleep(200);
                    string captured = tab.EvalJs(@"
(function(){
  var u = window.__dg_last_hh_url || '';
  if (u) return u;
  var c = window.__dg_cards && window.__dg_cards[" + cardIdx + @"];
  if (c) {
    var links = c.querySelectorAll('a[href]');
    for (var i = 0; i < links.length; i++) {
      var h = links[i].href || links[i].getAttribute('href') || '';
      if (/hh\.ru|headhunter/i.test(h)) return h;
    }
  }
  return '';
})()", ctxId) ?? "";
                    if (!string.IsNullOrEmpty(captured) && captured.IndexOf("hh", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        tab.PressEscape();
                        return captured.Trim();
                    }
                }
                tab.PressEscape();
            }
            catch { }
            return "";
        }

        public static void Enrich(BrowserEngine eng, VacancyItem item, bool showBrowser, Action<string> log)
        {
            if (item == null || string.IsNullOrWhiteSpace(item.SourceUrl)) return;
            string url = item.SourceUrl.Trim();
            if (url.IndexOf("hh.ru", StringComparison.OrdinalIgnoreCase) < 0 &&
                url.IndexOf("hh.", StringComparison.OrdinalIgnoreCase) < 0)
                return;

            CdpTab tab = null;
            try
            {
                tab = eng.CreateTab();
                if (tab == null) return;

                tab.Navigate(url);
                Thread.Sleep(1800);

                string clickJs = @"
(function(){
  var clicked = false;
  var re = /(показать\s+(контакты|телефон|номер)|контактные\s+данные|позвонить)/i;
  var els = document.querySelectorAll('button, a, [role=""button""]');
  for (var i = 0; i < els.length; i++) {
    var el = els[i];
    if (el.offsetWidth === 0 && el.offsetHeight === 0) continue;
    var t = (el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim();
    if (t && t.length <= 50 && re.test(t)) {
      try { el.scrollIntoView({block: 'center'}); } catch(e) {}
      try { el.click(); clicked = true; } catch(e) {}
    }
  }
  return clicked ? '1' : '0';
})()";
                string didClick = tab.EvalJs(clickJs, 0);
                if (didClick == "1") Thread.Sleep(1200);

                string raw = tab.EvalJs(@"
(function(){
  var fio = '';
  var sels = [
    '[data-qa=""vacancy-contacts__fio""]',
    '[data-qa=""bloko-header-2""]',
    '[class*=""contact""] [class*=""name""]',
    '[class*=""Contact""] [class*=""fio""]'
  ];
  for (var i = 0; i < sels.length; i++) {
    var el = document.querySelector(sels[i]);
    if (el) {
      var t = (el.innerText || '').replace(/\s+/g, ' ').trim();
      if (t && t.length >= 2 && t.length <= 80) { fio = t; break; }
    }
  }
  var tels = Array.from(document.querySelectorAll('a[href^=""tel:""]')).map(function(a){ return a.getAttribute('href') + ' ' + (a.innerText || ''); }).join(' ');
  var mails = Array.from(document.querySelectorAll('a[href^=""mailto:""]')).map(function(a){ return a.getAttribute('href') + ' ' + (a.innerText || ''); }).join(' ');
  var bodyTxt = document.body ? (document.body.innerText || '') : '';
  var bodyHtml = document.documentElement ? (document.documentElement.outerHTML || '').substring(0, 120000) : '';
  return fio + '|||S|||' + tels + '|||S|||' + mails + '|||S|||' + bodyTxt + '|||S|||' + bodyHtml;
})()", 0) ?? "";

                string[] parts = raw.Split(new string[] { "|||S|||" }, StringSplitOptions.None);
                string fio = parts.Length > 0 ? TextUtil.Clean(parts[0]) : "";
                string tels = parts.Length > 1 ? parts[1] : "";
                string mails = parts.Length > 2 ? parts[2] : "";
                string bodyTxt = parts.Length > 3 ? parts[3] : "";
                string bodyHtml = parts.Length > 4 ? parts[4] : "";

                if (!string.IsNullOrEmpty(fio) && !TextUtil.IsGarbageContactPerson(fio))
                    item.ContactPerson = fio;

                if (string.IsNullOrWhiteSpace(item.ContactPerson))
                {
                    Match mFio = Regex.Match(bodyTxt, @"Контактн[аяоые]+\s+лиц[ао]\s*:?\s*([А-ЯЁ][а-яё]+\s+[А-ЯЁ][а-яё]+(?:\s+[А-ЯЁ][а-яё]+)?)", RegexOptions.IgnoreCase);
                    if (mFio.Success && !TextUtil.IsGarbageContactPerson(mFio.Groups[1].Value))
                        item.ContactPerson = TextUtil.Clean(mFio.Groups[1].Value);
                }

                List<string> phones = TextUtil.ExtractAllPhones(tels + " " + bodyTxt);
                if (phones.Count > 0)
                    item.Phone = string.Join(", ", phones.ToArray());

                string emails = TextUtil.ExtractEmails(mails + " " + bodyTxt);
                if (!string.IsNullOrEmpty(emails))
                    item.Email = emails;
            }
            catch { }
            finally
            {
                if (tab != null)
                {
                    try { tab.Dispose(); } catch { }
                }
            }
        }
    }

    public static class TwoGisListScraper
    {
        private const string FindCardsJs = @"
(function(){
  function getActionButtons() {
    var all = document.querySelectorAll('button, a, [role=""button""], div, span');
    var btns = [];
    for (var i = 0; i < all.length; i++) {
      var el = all[i];
      if (el.offsetWidth === 0 && el.offsetHeight === 0) continue;
      if (el.children && el.children.length > 2) continue;
      var t = (el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim();
      if (/^(позвонить|смотреть\s+на\s+сайте)$/i.test(t)) {
        var dup = false;
        for (var j = 0; j < btns.length; j++) {
          if (btns[j].contains(el) || el.contains(btns[j])) { dup = true; break; }
        }
        if (!dup) btns.push(el);
      }
    }
    return btns;
  }

  function findCardContainer(btn, allBtns) {
    var cur = btn.parentElement;
    var best = cur;
    while (cur && cur !== document.body) {
      var cnt = 0;
      for (var k = 0; k < allBtns.length; k++) {
        if (cur.contains(allBtns[k])) cnt++;
      }
      if (cnt > 1) break;
      var txt = (cur.innerText || '').trim();
      var lines = txt.split(/\r?\n/).map(function(s){ return s.trim(); }).filter(Boolean);
      if (lines.length >= 3 && lines.length <= 16) {
        best = cur;
      }
      cur = cur.parentElement;
    }
    return best;
  }

  function isHhCard(card, btnText) {
    if (/смотреть\s+на\s+сайте/i.test(btnText || '')) return true;
    if (!card) return false;
    var html = (card.innerHTML || '').toLowerCase();
    var text = (card.innerText || '').toLowerCase();
    if (/hh\.ru|headhunter|hhcdn|смотреть\s+на\s+сайте/.test(html) || /\bhh\.ru\b|\bheadhunter\b|смотреть\s+на\s+сайте/.test(text)) return true;
    var links = card.querySelectorAll('a[href]');
    for (var i = 0; i < links.length; i++) {
      if (/hh\.ru|headhunter/i.test(links[i].href || '')) return true;
    }
    var imgs = card.querySelectorAll('img');
    for (var j = 0; j < imgs.length; j++) {
      var s = (imgs[j].getAttribute('src') || '') + ' ' + (imgs[j].getAttribute('alt') || '') + ' ' + (imgs[j].getAttribute('title') || '');
      if (/hh\.ru|headhunter|hhcdn|\/hh[_\-\.]/i.test(s)) return true;
    }
    return false;
  }

  var btns = getActionButtons();
  window.__dg_btns = btns;
  window.__dg_cards = [];
  var out = [];

  for (var i = 0; i < btns.length; i++) {
    var btn = btns[i];
    var btnText = (btn.innerText || btn.textContent || '').replace(/\s+/g, ' ').trim();
    var canClickCall = /^позвонить$/i.test(btnText);
    var card = findCardContainer(btn, btns);
    window.__dg_cards.push(card);
    var hhFlag = isHhCard(card, btnText) ? '1' : '0';

    var rawText = card ? (card.innerText || '') : '';
    var lines = rawText.split(/\r?\n/).map(function(s){ return s.replace(/\s+/g, ' ').trim(); }).filter(function(s){
      return s.length > 0 && !/^(позвонить|смотреть\s+на\s+сайте|откликнуться)$/i.test(s);
    });

    var title = lines.length > 0 ? lines[0] : '';
    var salary = '';
    var company = '';
    var address = '';

    if (lines.length >= 2) {
      var idx = 1;
      if (/₽|руб|зарплат|договор/i.test(lines[idx])) {
        salary = lines[idx];
        idx++;
      }
      if (idx < lines.length) {
        company = lines[idx];
        idx++;
      }
      if (idx < lines.length) {
        address = lines.slice(idx).join(', ');
      }
    }

    var href = '';
    if (card) {
      var a = card.querySelector('a[href*=""vacanc""], a[href*=""firm""], a[href*=""hh.ru""]');
      if (a && a.href) href = a.href;
    }

    out.push(i + '|||F|||' + title + '|||F|||' + salary + '|||F|||' + company + '|||F|||' + address + '|||F|||' + href + '|||F|||' + hhFlag + '|||F|||' + (canClickCall ? '1' : '0'));
  }
  return out.join('\n|||CARD|||\n');
})()";

        public static void Run(
            CdpTab tab,
            RunOptions opts,
            string currentUrl,
            string currentCityName,
            Action<VacancyItem, string> onItemFound,
            Action<VacancyItem, string> onHhItemFound,
            Action<string> log,
            Action<string> setStatus,
            Func<bool> isStopped)
        {
            log(string.Format("[{0}] Открываю страницу 2ГИС: {1}", currentCityName, currentUrl));
            tab.Navigate(currentUrl);

            int ctxId = -1;
            DateTime waitStart = DateTime.Now;
            while ((DateTime.Now - waitStart).TotalSeconds < 18.0)
            {
                if (isStopped()) return;
                Thread.Sleep(500);
                ctxId = tab.FindVacanciesFrameContext(log);
                if (ctxId >= 0) break;
            }

            if (ctxId < 0)
            {
                string diagUrl = tab.EvalJs("location.href || ''", 0);
                string diagTitle = tab.EvalJs("document.title || ''", 0);
                string diagTxt = tab.EvalJs("(document.body ? document.body.innerText : '').substring(0, 300)", 0);
                log(string.Format("⚠ Карточки вакансий не найдены за 18 сек. URL={0} | Title={1} | Текст={2}", diagUrl, diagTitle, TextUtil.Clean(diagTxt)));
                return;
            }

            Thread.Sleep(800);

            HashSet<string> sessionKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            string[] kwTerms = string.IsNullOrWhiteSpace(opts.KeywordFilter)
                ? new string[0]
                : opts.KeywordFilter.ToLowerInvariant().Split(new char[] { ',', ';' }, StringSplitOptions.RemoveEmptyEntries);

            int totalCollected = 0;
            int emptyScrolls = 0;

            for (int scrollStep = 0; scrollStep < Math.Max(1, opts.MaxScrolls); scrollStep++)
            {
                if (isStopped()) break;
                if (opts.MaxItemsLimit > 0 && totalCollected >= opts.MaxItemsLimit) break;

                string rawCards = tab.EvalJs(FindCardsJs, ctxId);
                if (string.IsNullOrEmpty(rawCards))
                {
                    emptyScrolls++;
                    log(string.Format("Карточки вакансий не найдены на шаге {0} (попытка {1}/8) — пробую доскроллить...", scrollStep + 1, emptyScrolls));
                    if (emptyScrolls >= 4)
                    {
                        int newCtx = tab.FindVacanciesFrameContext(log);
                        if (newCtx >= 0) ctxId = newCtx;
                    }
                    if (emptyScrolls >= 8) break;
                    tab.EvalJs(@"
(function(){
  try { window.scrollBy(0, 900); } catch(e) {}
  var divs = document.querySelectorAll('div');
  for (var i = 0; i < divs.length; i++) {
    var d = divs[i];
    if (d.scrollHeight > d.clientHeight + 200 && d.clientHeight > 200) {
      d.scrollTop = d.scrollTop + 700;
    }
  }
})()", ctxId);
                    Thread.Sleep(1500);
                    continue;
                }

                string[] cardBlocks = rawCards.Split(new string[] { "\n|||CARD|||\n" }, StringSplitOptions.RemoveEmptyEntries);
                int newOnThisScroll = 0;

                foreach (string block in cardBlocks)
                {
                    if (isStopped()) break;
                    if (opts.MaxItemsLimit > 0 && totalCollected >= opts.MaxItemsLimit) break;

                    string[] f = block.Split(new string[] { "|||F|||" }, StringSplitOptions.None);
                    if (f.Length < 8) continue;

                    int cardIdx;
                    if (!int.TryParse(f[0].Trim(), out cardIdx)) continue;

                    string title = TextUtil.Clean(f[1]);
                    string salary = TextUtil.Clean(f[2]);
                    string company = TextUtil.Clean(f[3]);
                    string address = TextUtil.Clean(f[4]);
                    string cardHref = TextUtil.Clean(f[5]);
                    bool isHh = f[6].Trim() == "1" || TextUtil.IsHhSource(cardHref, title, company, address);
                    bool canClickCall = f[7].Trim() == "1";

                    if (string.IsNullOrEmpty(title)) continue;

                    string cardKey = TextUtil.BuildCardKey(title, company, address);
                    if (!sessionKeys.Add(cardKey)) continue;

                    newOnThisScroll++;

                    if (isHh)
                    {
                        if (opts.CollectHhRu)
                        {
                            VacancyItem hhItem = new VacancyItem
                            {
                                Title = title,
                                Salary = salary,
                                Company = company,
                                Address = address,
                                Phone = "",
                                SourceUrl = !string.IsNullOrEmpty(cardHref) ? cardHref : currentUrl,
                                ParsedAt = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"),
                                CardIndex = cardIdx,
                                FrameContextId = ctxId,
                                IsHhCandidate = true
                            };
                            hhItem.TitlesList.Add(title);
                            if (!string.IsNullOrWhiteSpace(company)) hhItem.CompaniesList.Add(company);
                            if (!string.IsNullOrWhiteSpace(address)) hhItem.AddressesList.Add(address);

                            onHhItemFound(hhItem, cardKey);
                            log(string.Format("↗ [HH.ru] {0} | {1} | {2}", title, salary, company));
                        }
                        else
                        {
                            log("⏭ Пропуск (hh.ru / «Смотреть на сайте»): " + title + " — " + company);
                        }
                        continue;
                    }

                    if (kwTerms.Length > 0)
                    {
                        string hay = (title + " " + company + " " + address).ToLowerInvariant();
                        bool matched = false;
                        foreach (string t in kwTerms)
                        {
                            string tt = t.Trim();
                            if (!string.IsNullOrEmpty(tt) && hay.Contains(tt)) { matched = true; break; }
                        }
                        if (!matched) continue;
                    }

                    // История не пропускает вакансии между запусками

                    setStatus(string.Format("Прокрутка {0}/{1} | Собрано: {2} | {3}", scrollStep + 1, opts.MaxScrolls, totalCollected, title));

                    string phone = "";
                    if (opts.ClickCallButton && canClickCall)
                    {
                        phone = ClickCallAndGetPhone(tab, ctxId, cardIdx, log);
                    }

                    if (opts.OnlyWithPhone && string.IsNullOrWhiteSpace(phone))
                    {
                        log("⏭ Нет телефона: " + title + " — " + company);
                        continue;
                    }

                    VacancyItem item = new VacancyItem
                    {
                        Title = title,
                        Salary = salary,
                        Company = company,
                        Address = address,
                        Phone = phone,
                        SourceUrl = !string.IsNullOrEmpty(cardHref) ? cardHref : currentUrl,
                        ParsedAt = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss")
                    };
                    item.TitlesList.Add(title);
                    if (!string.IsNullOrWhiteSpace(company)) item.CompaniesList.Add(company);
                    if (!string.IsNullOrWhiteSpace(address)) item.AddressesList.Add(address);

                    totalCollected++;
                    onItemFound(item, cardKey);
                    log(string.Format("✓ [{0}] {1} | {2} | {3} | {4}", totalCollected, title, salary, company, phone));
                }

                if (opts.MaxItemsLimit > 0 && totalCollected >= opts.MaxItemsLimit) break;

                if (newOnThisScroll == 0)
                {
                    emptyScrolls++;
                    // Пробуем нажать кнопку догрузки, если она есть
                    tab.EvalJs(@"
(function(){
  var re = /(показать\s+ещ[её]|загрузить\s+ещ[её]|ещ[её]\s+ваканс)/i;
  var els = document.querySelectorAll('button, a, [role=""button""]');
  for (var i = 0; i < els.length; i++) {
    var t = (els[i].innerText || els[i].textContent || '').replace(/\s+/g, ' ').trim();
    if (t && t.length <= 40 && re.test(t)) {
      try { els[i].scrollIntoView({block:'center'}); els[i].click(); } catch(e) {}
    }
  }
})()", ctxId);
                    // Bounce scroll: на 3-й, 8-й и 16-й пустой попытке слегка откатываемся вверх, чтобы спровоцировать подгрузку
                    if (emptyScrolls == 3 || emptyScrolls == 8 || emptyScrolls == 16)
                    {
                        log(string.Format("Bounce-откат и пауза (попытка {0}/25) — будим ленивую подгрузку...", emptyScrolls));
                        tab.EvalJs(@"
(function(){
  var arr = window.__dg_cards || [];
  var ref = arr.length > 0 ? arr[arr.length - 1] : null;
  if (ref) {
    var sc = ref.parentElement;
    while (sc && sc !== document.body) {
      if (sc.scrollHeight > sc.clientHeight + 50) {
        sc.scrollTop = Math.max(0, sc.scrollTop - 450);
        return 'BOUNCE_SC';
      }
      sc = sc.parentElement;
    }
  }
  window.scrollBy(0, -450);
  return 'BOUNCE_WIN';
})()", ctxId);
                        Thread.Sleep(1400);
                    }
                    if (emptyScrolls >= 25)
                    {
                        log("Новых карточек больше не подгружается после 25 попыток — завершаю прокрутку.");
                        break;
                    }
                }
                else
                {
                    emptyScrolls = 0;
                }

                // Запоминаем количество карточек и высоту контейнера до скролла
                string beforeMetrics = tab.EvalJs(@"
(function(){
  var arr = window.__dg_cards || [];
  var h = document.body ? document.body.scrollHeight : 0;
  if (arr.length > 0) {
    var sc = arr[arr.length - 1].parentElement;
    while (sc && sc !== document.body) {
      if (sc.scrollHeight > sc.clientHeight + 50) { h = sc.scrollHeight; break; }
      sc = sc.parentElement;
    }
  }
  return arr.length + '|' + h;
})()", ctxId) ?? "0|0";

                string scrolled = tab.EvalJs(@"
(function(){
  var arr = window.__dg_cards || [];
  var ref = arr.length > 0 ? arr[arr.length - 1] : null;
  if (ref) {
    try { ref.scrollIntoView({block: 'start'}); } catch(e) {}
    var sc = ref.parentElement;
    while (sc && sc !== document.body) {
      if (sc.scrollHeight > sc.clientHeight + 50) {
        var prev = sc.scrollTop;
        sc.scrollTop = sc.scrollTop + Math.max(500, sc.clientHeight * 0.85);
        if (sc.scrollTop > prev) return 'SCROLLED';
      }
      sc = sc.parentElement;
    }
  }
  window.scrollBy(0, 800);
  return 'WIN';
})()", ctxId);

                log(string.Format("Прокрутка {0}/{1} ({2}) — жду рост списка...", scrollStep + 1, opts.MaxScrolls, scrolled));

                // Динамическое ожидание роста числа карточек или scrollHeight (до ~5 сек)
                DateTime waitGrowStart = DateTime.Now;
                bool grew = false;
                while ((DateTime.Now - waitGrowStart).TotalSeconds < 5.0)
                {
                    Thread.Sleep(500);
                    string afterMetrics = tab.EvalJs(@"
(function(){
  var cnt = document.querySelectorAll('a[href*=""vacanc""], button, [role=""button""]').length;
  var arr = window.__dg_cards || [];
  var h = document.body ? document.body.scrollHeight : 0;
  if (arr.length > 0) {
    var sc = arr[arr.length - 1].parentElement;
    while (sc && sc !== document.body) {
      if (sc.scrollHeight > sc.clientHeight + 50) { h = sc.scrollHeight; break; }
      sc = sc.parentElement;
    }
  }
  return arr.length + '|' + h;
})()", ctxId) ?? beforeMetrics;
                    if (afterMetrics != beforeMetrics)
                    {
                        grew = true;
                        break;
                    }
                }
                if (!grew) Thread.Sleep(400);
            }
        }

        private static string ClickCallAndGetPhone(CdpTab tab, int ctxId, int cardIdx, Action<string> log)
        {
            string beforeFrameText = tab.EvalJs("(document.body ? document.body.innerText : '') + ' ' + Array.from(document.querySelectorAll('a[href^=\"tel:\"]')).map(a => a.getAttribute('href')).join(' ')", ctxId) ?? "";
            string beforeMainText = ctxId > 0
                ? (tab.EvalJs("(document.body ? document.body.innerText : '') + ' ' + Array.from(document.querySelectorAll('a[href^=\"tel:\"]')).map(a => a.getAttribute('href')).join(' ')", 0) ?? "")
                : "";

            HashSet<string> beforeNorms = new HashSet<string>();
            foreach (string p in TextUtil.ExtractAllPhones(beforeFrameText + " " + beforeMainText))
                beforeNorms.Add(TextUtil.NormalizePhoneDigits(p));

            string clickRes = tab.EvalJs(string.Format(@"
(function(){{
  var b = window.__dg_btns && window.__dg_btns[{0}];
  if (!b) return 'NOBTN';
  try {{ b.scrollIntoView({{block: 'center'}}); }} catch(e) {{}}
  try {{ b.click(); }} catch(e) {{}}
  return 'CLICKED';
}})()", cardIdx), ctxId);

            if (clickRes != "CLICKED") return "";

            string foundPhone = "";
            DateTime start = DateTime.Now;
            while ((DateTime.Now - start).TotalSeconds < 3.0)
            {
                Thread.Sleep(180);

                string cardNow = tab.EvalJs(string.Format(@"
(function(){{
  var c = window.__dg_cards && window.__dg_cards[{0}];
  if (!c) return '';
  var t = c.innerText || '';
  var tels = Array.from(c.querySelectorAll('a[href^=""tel:""]')).map(function(a){{ return a.getAttribute('href'); }}).join(' ');
  return t + ' ' + tels;
}})()", cardIdx), ctxId) ?? "";

                List<string> cardPhones = TextUtil.ExtractAllPhones(cardNow);
                if (cardPhones.Count > 0)
                {
                    foundPhone = string.Join(", ", cardPhones.ToArray());
                    break;
                }

                string afterFrameText = tab.EvalJs("(document.body ? document.body.innerText : '') + ' ' + Array.from(document.querySelectorAll('a[href^=\"tel:\"]')).map(a => a.getAttribute('href')).join(' ')", ctxId) ?? "";
                string afterMainText = ctxId > 0
                    ? (tab.EvalJs("(document.body ? document.body.innerText : '') + ' ' + Array.from(document.querySelectorAll('a[href^=\"tel:\"]')).map(a => a.getAttribute('href')).join(' ')", 0) ?? "")
                    : "";

                List<string> newPhones = new List<string>();
                foreach (string p in TextUtil.ExtractAllPhones(afterFrameText + " " + afterMainText))
                {
                    string norm = TextUtil.NormalizePhoneDigits(p);
                    if (!beforeNorms.Contains(norm))
                        newPhones.Add(p);
                }

                if (newPhones.Count > 0)
                {
                    foundPhone = string.Join(", ", newPhones.ToArray());
                    tab.PressEscape();
                    Thread.Sleep(150);
                    break;
                }
            }

            return foundPhone;
        }
    }

    public class MainForm : Form
    {
        private ComboBox cmbCities;
        private TextBox txtCityName;
        private Button btnSaveCity;
        private Button btnDelCity;
        private TextBox txtStartUrl;
        private TextBox txtKeyword;
        private NumericUpDown numScrolls;
        private CheckBox chkClickCall;
        private CheckBox chkOnlyWithPhone;
        private CheckBox chkCollectHh;
        private CheckBox chkHistoryDedup;
        private CheckBox chkShowBrowser;
        private TextBox txtProxy;
        private TextBox txtOutput;
        private Button btnBrowse;

        private Button btnStart;
        private Button btnTest10;
        private Button btnStop;
        private Button btnSave;
        private Button btnClearHistory;
        private Button btnOpenBrowser;
        private Button btnSettings;
        private Button btnHhFindContacts;

        private Label lblStatus;
        private Label lblTimer;
        private Label lblHistoryInfo;
        private DataGridView grid;
        private TextBox txtLog;

        private System.Windows.Forms.Timer uiTimer;
        private DateTime startedAt;
        private Process visibleProc;

        private readonly object dataLock = new object();
        private readonly List<VacancyItem> items = new List<VacancyItem>();
        private readonly Dictionary<string, int> phoneRowIndex = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        private readonly List<VacancyItem> hhItems = new List<VacancyItem>();
        private DataGridView hhGrid;
        private TabControl resultsTabs;
        private volatile bool stopRequested = false;
        private volatile int maxItemsLimit = 0;

        public MainForm()
        {
            HistoryStore.Load();
            SavedCitiesStore.Load();
            BuildUi();
            RefreshHistoryLabel();
        }

        private void BuildUi()
        {
            this.Text = "2ГИС Вакансии — Парсер v17";
            this.Size = new Size(1220, 780);
            this.MinimumSize = new Size(1000, 660);
            this.StartPosition = FormStartPosition.CenterScreen;
            this.Font = new Font("Segoe UI", 9.5f);
            this.BackColor = Color.FromArgb(244, 246, 249);

            Panel topBar = new Panel { Dock = DockStyle.Top, Height = 50, BackColor = Color.FromArgb(22, 101, 52) };
            Label lblBrand = new Label
            {
                Text = "2ГИС Вакансии — Парсер v17",
                Left = 14,
                Top = 12,
                Width = 250,
                ForeColor = Color.White,
                Font = new Font("Segoe UI", 11.5f, FontStyle.Bold)
            };

            btnOpenBrowser = new Button
            {
                Text = "Открыть 2ГИС в браузере",
                Left = 275,
                Top = 10,
                Width = 195,
                Height = 30,
                BackColor = Color.FromArgb(21, 128, 61),
                ForeColor = Color.White,
                FlatStyle = FlatStyle.Flat
            };
            btnOpenBrowser.FlatAppearance.BorderSize = 1;
            btnOpenBrowser.FlatAppearance.BorderColor = Color.FromArgb(134, 239, 172);
            btnOpenBrowser.Click += OnOpenBrowserClicked;

            btnSettings = new Button
            {
                Text = "Настройки / HH.ru",
                Left = 478,
                Top = 10,
                Width = 155,
                Height = 30,
                BackColor = Color.FromArgb(15, 118, 110),
                ForeColor = Color.White,
                FlatStyle = FlatStyle.Flat
            };
            btnSettings.FlatAppearance.BorderSize = 1;
            btnSettings.FlatAppearance.BorderColor = Color.FromArgb(153, 246, 228);
            btnSettings.Click += OnSettingsClicked;

            lblHistoryInfo = new Label
            {
                Text = "",
                Left = 648,
                Top = 15,
                Width = 540,
                ForeColor = Color.FromArgb(220, 252, 231),
                Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right
            };
            topBar.Controls.AddRange(new Control[] { lblBrand, btnOpenBrowser, btnSettings, lblHistoryInfo });

            Panel urlPanel = new Panel { Dock = DockStyle.Top, Height = 112, BackColor = Color.FromArgb(248, 250, 252), Padding = new Padding(10, 6, 10, 6) };
            urlPanel.Controls.Add(new Label { Text = "Город:", Left = 12, Top = 13, Width = 50 });
            cmbCities = new ComboBox { Left = 66, Top = 10, Width = 240, DropDownStyle = ComboBoxStyle.DropDownList };
            cmbCities.SelectedIndexChanged += OnCitySelectedChanged;

            urlPanel.Controls.Add(new Label { Text = "Имя:", Left = 320, Top = 13, Width = 40 });
            txtCityName = new TextBox { Left = 362, Top = 10, Width = 180 };

            btnSaveCity = new Button { Text = "Сохранить ссылку", Left = 552, Top = 9, Width = 135, Height = 26 };
            btnSaveCity.Click += OnSaveCityClicked;

            btnDelCity = new Button { Text = "Удалить", Left = 695, Top = 9, Width = 80, Height = 26 };
            btnDelCity.Click += OnDeleteCityClicked;

            urlPanel.Controls.Add(new Label { Text = "Ссылка 2ГИС:", Left = 12, Top = 45, Width = 95 });
            txtStartUrl = new TextBox
            {
                Left = 112,
                Top = 42,
                Width = 1060,
                Text = "https://2gis.ru/moscow/vacancies",
                Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right
            };

            urlPanel.Controls.Add(new Label { Text = "Фильтр слов:", Left = 12, Top = 78, Width = 95 });
            txtKeyword = new TextBox { Left = 112, Top = 75, Width = 380 };
            urlPanel.Controls.Add(new Label { Text = "(необязательно, через запятую)", Left = 500, Top = 78, Width = 230, ForeColor = Color.Gray });

            urlPanel.Controls.Add(new Label { Text = "Прокси:", Left = 740, Top = 78, Width = 58 });
            txtProxy = new TextBox { Left = 802, Top = 75, Width = 370, Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right };

            urlPanel.Controls.AddRange(new Control[] { cmbCities, txtCityName, btnSaveCity, btnDelCity, txtStartUrl, txtKeyword, txtProxy });
            RefreshCitiesCombo();

            Panel optsPanel = new Panel { Dock = DockStyle.Top, Height = 82, BackColor = Color.White, Padding = new Padding(10, 6, 10, 6) };
            optsPanel.Controls.Add(new Label { Text = "Прокруток:", Left = 12, Top = 14, Width = 75 });
            numScrolls = new NumericUpDown { Left = 90, Top = 11, Width = 68, Minimum = 1, Maximum = 10000, Value = 1500 };

            chkClickCall = new CheckBox { Text = "Нажимать «Позвонить»", Left = 158, Top = 12, Width = 170, Checked = true };
            chkOnlyWithPhone = new CheckBox { Text = "Только с телефоном", Left = 335, Top = 12, Width = 155, Checked = false };
            chkCollectHh = new CheckBox { Text = "Собирать hh.ru в отд. вкладку", Left = 490, Top = 12, Width = 210, Checked = true };
            chkHistoryDedup = new CheckBox { Text = "История (запись)", Left = 706, Top = 12, Width = 140, Checked = false };
            chkShowBrowser = new CheckBox { Text = "Показывать браузер", Left = 858, Top = 12, Width = 160, Checked = false };

            optsPanel.Controls.Add(new Label { Text = "Файл .xlsx:", Left = 12, Top = 47, Width = 82 });
            txtOutput = new TextBox
            {
                Left = 98,
                Top = 44,
                Width = 950,
                Text = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Desktop),
                    "2gis_vacancies_" + DateTime.Now.ToString("yyyyMMdd_HHmm") + ".xlsx"),
                Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right
            };
            btnBrowse = new Button { Text = "Обзор...", Left = 1058, Top = 43, Width = 112, Height = 26, Anchor = AnchorStyles.Top | AnchorStyles.Right };
            btnBrowse.Click += OnBrowseClicked;

            optsPanel.Controls.AddRange(new Control[] { numScrolls, chkClickCall, chkOnlyWithPhone, chkCollectHh, chkHistoryDedup, chkShowBrowser, txtOutput, btnBrowse });

            Panel actPanel = new Panel { Dock = DockStyle.Top, Height = 46, BackColor = Color.FromArgb(244, 246, 249), Padding = new Padding(10, 6, 10, 6) };
            btnStart = new Button { Text = "▶ Старт", Left = 12, Top = 7, Width = 110, Height = 32, BackColor = Color.FromArgb(22, 163, 74), ForeColor = Color.White, FlatStyle = FlatStyle.Flat };
            btnStart.FlatAppearance.BorderSize = 0;
            btnStart.Click += delegate { maxItemsLimit = 0; StartRun(); };

            btnTest10 = new Button { Text = "Тест: 10", Left = 130, Top = 7, Width = 105, Height = 32 };
            btnTest10.Click += delegate { maxItemsLimit = 10; StartRun(); };

            btnStop = new Button { Text = "■ Стоп", Left = 243, Top = 7, Width = 95, Height = 32, Enabled = false };
            btnStop.Click += delegate { stopRequested = true; lblStatus.Text = "Остановка..."; };

            btnSave = new Button { Text = "Сохранить .xlsx", Left = 346, Top = 7, Width = 135, Height = 32 };
            btnSave.Click += OnSaveClicked;

            btnClearHistory = new Button { Text = "Сбросить историю", Left = 489, Top = 7, Width = 145, Height = 32 };
            btnClearHistory.Click += OnClearHistoryClicked;

            lblTimer = new Label { Text = "00:00:00", Left = 648, Top = 13, Width = 85, Font = new Font("Segoe UI", 9.5f, FontStyle.Bold), ForeColor = Color.FromArgb(22, 163, 74) };
            lblStatus = new Label { Text = "Готов.", Left = 740, Top = 13, Width = 430, AutoEllipsis = true, Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right };

            actPanel.Controls.AddRange(new Control[] { btnStart, btnTest10, btnStop, btnSave, btnClearHistory, lblTimer, lblStatus });

            grid = new DataGridView
            {
                Dock = DockStyle.Fill,
                AllowUserToAddRows = false,
                ReadOnly = true,
                SelectionMode = DataGridViewSelectionMode.FullRowSelect,
                AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.None,
                RowHeadersVisible = false,
                BackgroundColor = Color.White
            };
            try
            {
                typeof(DataGridView).InvokeMember("DoubleBuffered",
                    BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.SetProperty,
                    null, grid, new object[] { true });
            }
            catch { }

            grid.Columns.Add("Num", "№");
            grid.Columns.Add("Title", "Название должности");
            grid.Columns.Add("Salary", "Зарплата");
            grid.Columns.Add("Company", "Название компании");
            grid.Columns.Add("Address", "Адрес");
            grid.Columns.Add("Phone", "Телефон");
            grid.Columns.Add("Url", "Ссылка");
            grid.Columns.Add("Parsed", "Дата сбора");

            grid.Columns["Num"].Width = 45;
            grid.Columns["Title"].Width = 280;
            grid.Columns["Salary"].Width = 200;
            grid.Columns["Company"].Width = 240;
            grid.Columns["Address"].Width = 300;
            grid.Columns["Phone"].Width = 155;
            grid.Columns["Url"].Width = 200;
            grid.Columns["Parsed"].Width = 135;

            txtLog = new TextBox
            {
                Dock = DockStyle.Bottom,
                Height = 150,
                Multiline = true,
                ReadOnly = true,
                ScrollBars = ScrollBars.Vertical,
                BackColor = Color.FromArgb(15, 23, 42),
                ForeColor = Color.FromArgb(226, 232, 240),
                Font = new Font("Consolas", 9f)
            };

            Splitter spl = new Splitter { Dock = DockStyle.Bottom, Height = 5 };

            uiTimer = new System.Windows.Forms.Timer { Interval = 500 };
            uiTimer.Tick += delegate
            {
                TimeSpan ts = DateTime.Now - startedAt;
                lblTimer.Text = string.Format("{0:00}:{1:00}:{2:00}", (int)ts.TotalHours, ts.Minutes, ts.Seconds);
            };

                        hhGrid = new DataGridView
            {
                Dock = DockStyle.Fill,
                AllowUserToAddRows = false,
                ReadOnly = true,
                SelectionMode = DataGridViewSelectionMode.FullRowSelect,
                AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.None,
                RowHeadersVisible = false,
                BackgroundColor = Color.White
            };
            hhGrid.Columns.Add("Num", "№");
            hhGrid.Columns.Add("Title", "Название должности");
            hhGrid.Columns.Add("Salary", "Зарплата");
            hhGrid.Columns.Add("Company", "Название компании");
            hhGrid.Columns.Add("Address", "Адрес");
            hhGrid.Columns.Add("Person", "Контактное лицо");
            hhGrid.Columns.Add("Phone", "Телефон");
            hhGrid.Columns.Add("Email", "Email");
            hhGrid.Columns.Add("Url", "Ссылка");
            hhGrid.Columns.Add("Parsed", "Дата сбора");
            hhGrid.Columns["Num"].Width = 45;
            hhGrid.Columns["Title"].Width = 280;
            hhGrid.Columns["Salary"].Width = 200;
            hhGrid.Columns["Company"].Width = 240;
            hhGrid.Columns["Address"].Width = 300;
            hhGrid.Columns["Person"].Width = 170;
            hhGrid.Columns["Phone"].Width = 150;
            hhGrid.Columns["Email"].Width = 190;
            hhGrid.Columns["Url"].Width = 220;
            hhGrid.Columns["Parsed"].Width = 135;

            resultsTabs = new TabControl { Dock = DockStyle.Fill };
            TabPage tab2Gis = new TabPage("2ГИС (с кнопкой Позвонить)");
            TabPage tabHh = new TabPage("HH.ru (отдельное окно)");
            Panel hhTopPanel = new Panel { Dock = DockStyle.Top, Height = 40, BackColor = Color.FromArgb(248, 250, 252) };
            btnHhFindContacts = new Button
            {
                Text = "Найти контакты (HH.ru)",
                Left = 8,
                Top = 6,
                Width = 205,
                Height = 28,
                BackColor = Color.FromArgb(37, 99, 235),
                ForeColor = Color.White,
                FlatStyle = FlatStyle.Flat
            };
            btnHhFindContacts.FlatAppearance.BorderSize = 0;
            btnHhFindContacts.Click += OnHhFindContactsClicked;
            Label lblHhHint = new Label
            {
                Text = "Сначала войдите в аккаунт HH.ru через «Настройки / HH.ru», затем нажмите «Найти контакты».",
                Left = 224,
                Top = 12,
                Width = 760,
                ForeColor = Color.FromArgb(71, 85, 105),
                AutoEllipsis = true
            };
            hhTopPanel.Controls.AddRange(new Control[] { btnHhFindContacts, lblHhHint });
            tab2Gis.Controls.Add(grid);
            tabHh.Controls.Add(hhGrid);
            tabHh.Controls.Add(hhTopPanel);
            resultsTabs.TabPages.Add(tab2Gis);
            resultsTabs.TabPages.Add(tabHh);

            this.Controls.Add(resultsTabs);
            this.Controls.Add(spl);
            this.Controls.Add(txtLog);
            this.Controls.Add(actPanel);
            this.Controls.Add(optsPanel);
            this.Controls.Add(urlPanel);
            this.Controls.Add(topBar);
        }

        private void RefreshHistoryLabel()
        {
            if (this.InvokeRequired) { this.BeginInvoke((Action)RefreshHistoryLabel); return; }
            lblHistoryInfo.Text = string.Format("История: {0} вакансий, {1} тел.", HistoryStore.KeyCount, HistoryStore.PhoneCount);
        }

        private void Log(string msg)
        {
            if (this.InvokeRequired)
            {
                this.BeginInvoke(new Action<string>(Log), msg);
                return;
            }
            txtLog.AppendText(string.Format("[{0:HH:mm:ss}] {1}\r\n", DateTime.Now, msg));
        }

        private void SetStatus(string msg)
        {
            if (this.InvokeRequired)
            {
                this.BeginInvoke(new Action<string>(SetStatus), msg);
                return;
            }
            lblStatus.Text = msg;
        }

        private void OnSettingsClicked(object sender, EventArgs e)
        {
            using (Form dlg = new Form())
            {
                dlg.Text = "Настройки — Аккаунт HH.ru";
                dlg.Size = new Size(470, 230);
                dlg.StartPosition = FormStartPosition.CenterParent;
                dlg.FormBorderStyle = FormBorderStyle.FixedDialog;
                dlg.MaximizeBox = false;
                dlg.MinimizeBox = false;
                dlg.Font = new Font("Segoe UI", 9.5f);

                Label lbl = new Label
                {
                    Text = "Для просмотра скрытых телефонов, ФИО и email на HH.ru" + Environment.NewLine + "войдите в свой аккаунт в профиле браузера парсера." + Environment.NewLine + Environment.NewLine + "После входа закройте окно браузера — сессия сохранится.",
                    Left = 18,
                    Top = 18,
                    Width = 420,
                    Height = 76
                };

                Button btnLoginHh = new Button
                {
                    Text = "Войти в аккаунт HH.ru",
                    Left = 18,
                    Top = 104,
                    Width = 205,
                    Height = 36,
                    BackColor = Color.FromArgb(220, 38, 38),
                    ForeColor = Color.White,
                    FlatStyle = FlatStyle.Flat
                };
                btnLoginHh.FlatAppearance.BorderSize = 0;
                btnLoginHh.Click += delegate
                {
                    visibleProc = BrowserEngine.LaunchVisibleBrowser(txtProxy.Text, "https://hh.ru/account/login");
                    if (visibleProc == null)
                    {
                        MessageBox.Show(dlg, "Не найден Chrome или Edge.", "Ошибка", MessageBoxButtons.OK, MessageBoxIcon.Error);
                        return;
                    }
                    Log("Открыт HH.ru для входа в аккаунт. После входа закройте браузер.");
                };

                Button btnCheckHh = new Button
                {
                    Text = "Открыть HH.ru",
                    Left = 233,
                    Top = 104,
                    Width = 120,
                    Height = 36
                };
                btnCheckHh.Click += delegate
                {
                    visibleProc = BrowserEngine.LaunchVisibleBrowser(txtProxy.Text, "https://hh.ru/");
                };

                Button btnClose = new Button { Text = "Закрыть", Left = 360, Top = 104, Width = 80, Height = 36 };
                btnClose.Click += delegate { dlg.Close(); };

                Label lblPath = new Label
                {
                    Text = "Профиль: " + BrowserEngine.ProfileDir,
                    Left = 18,
                    Top = 154,
                    Width = 420,
                    ForeColor = Color.Gray,
                    AutoEllipsis = true
                };

                dlg.Controls.AddRange(new Control[] { lbl, btnLoginHh, btnCheckHh, btnClose, lblPath });
                dlg.ShowDialog(this);
            }
        }

        private void OnHhFindContactsClicked(object sender, EventArgs e)
        {
            List<VacancyItem> snap;
            lock (dataLock) { snap = new List<VacancyItem>(hhItems); }
            if (snap.Count == 0)
            {
                MessageBox.Show(this, "Во вкладке HH.ru пока нет вакансий.", "Пусто", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }

            if (visibleProc != null && !visibleProc.HasExited)
            {
                try { visibleProc.Kill(); visibleProc.WaitForExit(1500); } catch { }
            }

            btnHhFindContacts.Enabled = false;
            btnStart.Enabled = false;
            btnTest10.Enabled = false;
            btnStop.Enabled = true;
            stopRequested = false;

            string proxy = txtProxy.Text.Trim();
            bool showBr = chkShowBrowser.Checked;
            string outPath = txtOutput.Text.Trim();

            Thread t = new Thread(delegate()
            {
                using (BrowserEngine eng = new BrowserEngine())
                {
                    try
                    {
                        if (!eng.Start(proxy, showBr, Log))
                        {
                            this.Invoke((Action)(() => MessageBox.Show(this, "Не удалось запустить браузер. Закройте окно профиля.", "Ошибка", MessageBoxButtons.OK, MessageBoxIcon.Error)));
                            return;
                        }

                        int updated = 0;
                        for (int i = 0; i < snap.Count; i++)
                        {
                            if (stopRequested) break;
                            VacancyItem it = snap[i];
                            string u = it.SourceUrl ?? "";
                            if (u.IndexOf("hh.ru", StringComparison.OrdinalIgnoreCase) < 0 &&
                                u.IndexOf("hh.", StringComparison.OrdinalIgnoreCase) < 0)
                                continue;

                            SetStatus(string.Format("HH.ru контакты: {0}/{1} — {2}", i + 1, snap.Count, it.Title));
                            HhContactScraper.Enrich(eng, it, showBr, Log);

                            int rowIdx = i;
                            this.Invoke((Action)(() =>
                            {
                                if (rowIdx < hhGrid.Rows.Count)
                                {
                                    DataGridViewRow r = hhGrid.Rows[rowIdx];
                                    r.Cells["Person"].Value = it.ContactPerson ?? "";
                                    r.Cells["Phone"].Value = it.Phone ?? "";
                                    r.Cells["Email"].Value = it.Email ?? "";
                                }
                            }));

                            if (!string.IsNullOrWhiteSpace(it.ContactPerson) ||
                                !string.IsNullOrWhiteSpace(it.Phone) ||
                                !string.IsNullOrWhiteSpace(it.Email))
                            {
                                updated++;
                                Log(string.Format("✓ [HH #{0}] {1} | {2} | {3}", i + 1, it.ContactPerson, it.Phone, it.Email));
                            }
                        }

                        string hhPath = Path.Combine(
                            Path.GetDirectoryName(outPath),
                            Path.GetFileNameWithoutExtension(outPath) + "_hh.xlsx");
                        XlsxExporter.Save(snap, hhPath, "HH.ru");
                        Log(string.Format("Поиск контактов HH.ru завершён. Найдено: {0}/{1}. Файл: {2}", updated, snap.Count, hhPath));
                    }
                    catch (Exception ex)
                    {
                        Log("Ошибка поиска контактов HH.ru: " + ex.Message);
                    }
                    finally
                    {
                        this.Invoke((Action)(() =>
                        {
                            btnHhFindContacts.Enabled = true;
                            btnStart.Enabled = true;
                            btnTest10.Enabled = true;
                            btnStop.Enabled = false;
                            SetStatus("Готово (HH.ru контакты).");
                        }));
                    }
                }
            });
            t.IsBackground = true;
            t.Start();
        }

        private void OnOpenBrowserClicked(object sender, EventArgs e)
        {
            string url = txtStartUrl.Text.Trim();
            if (string.IsNullOrEmpty(url)) url = "https://2gis.ru/moscow/vacancies";
            visibleProc = BrowserEngine.LaunchVisibleBrowser(txtProxy.Text, url);
            if (visibleProc == null)
            {
                MessageBox.Show(this, "Не найден Chrome или Edge.", "Ошибка", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }
            Log("Открыт браузер на 2ГИС. Закройте его перед нажатием «Старт».");
        }

        private void OnBrowseClicked(object sender, EventArgs e)
        {
            using (SaveFileDialog sfd = new SaveFileDialog())
            {
                sfd.Filter = "Excel Workbook (*.xlsx)|*.xlsx";
                sfd.FileName = Path.GetFileName(txtOutput.Text);
                if (sfd.ShowDialog(this) == DialogResult.OK)
                    txtOutput.Text = sfd.FileName;
            }
        }

        private void OnSaveClicked(object sender, EventArgs e)
        {
            List<VacancyItem> snap;
            lock (dataLock) { snap = new List<VacancyItem>(items); }
            if (snap.Count == 0)
            {
                MessageBox.Show(this, "Нет данных для сохранения.", "Пусто", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }
            XlsxExporter.Save(snap, txtOutput.Text);
            Log("Сохранено в .xlsx: " + txtOutput.Text);
            MessageBox.Show(this, "Файл сохранён:\n" + txtOutput.Text, "Готово", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }

        private void OnClearHistoryClicked(object sender, EventArgs e)
        {
            if (MessageBox.Show(this, "Очистить сохранённую историю вакансий и телефонов?", "Сброс истории",
                MessageBoxButtons.YesNo, MessageBoxIcon.Question) == DialogResult.Yes)
            {
                HistoryStore.ClearAll();
                RefreshHistoryLabel();
                Log("История очищена.");
            }
        }

        private int FindExistingRowByPhone(string phoneStr)
        {
            if (string.IsNullOrWhiteSpace(phoneStr)) return -1;
            foreach (string part in phoneStr.Split(','))
            {
                string norm = TextUtil.NormalizePhoneDigits(part);
                if (norm.Length >= 10 && phoneRowIndex.ContainsKey(norm))
                    return phoneRowIndex[norm];
            }
            return -1;
        }

        private void RegisterPhoneKeys(string phoneStr, int rowIdx)
        {
            if (string.IsNullOrWhiteSpace(phoneStr)) return;
            foreach (string part in phoneStr.Split(','))
            {
                string norm = TextUtil.NormalizePhoneDigits(part);
                if (norm.Length >= 10 && !phoneRowIndex.ContainsKey(norm))
                    phoneRowIndex[norm] = rowIdx;
            }
        }

        private void CommitItem(VacancyItem item, string cardKey, string outPath, bool recordHistory)
        {
            if (this.InvokeRequired)
            {
                this.Invoke(new Action<VacancyItem, string, string, bool>(CommitItem), item, cardKey, outPath, recordHistory);
                return;
            }

            List<VacancyItem> snapToSave = null;
            bool merged = false;
            int targetIdx = -1;

            lock (dataLock)
            {
                int existingIdx = FindExistingRowByPhone(item.Phone);
                if (existingIdx >= 0 && existingIdx < items.Count)
                {
                    VacancyItem existing = items[existingIdx];
                    TextUtil.MergeIntoExisting(existing, item);
                    RegisterPhoneKeys(existing.Phone, existingIdx);

                    DataGridViewRow row = grid.Rows[existingIdx];
                    row.Cells["Title"].Value = existing.Title;
                    row.Cells["Salary"].Value = existing.Salary;
                    row.Cells["Company"].Value = existing.Company;
                    row.Cells["Address"].Value = existing.Address;
                    row.Cells["Phone"].Value = existing.Phone;
                    row.Cells["Parsed"].Value = existing.ParsedAt;

                    merged = true;
                    targetIdx = existingIdx;
                }
                else
                {
                    targetIdx = items.Count;
                    items.Add(item);
                    RegisterPhoneKeys(item.Phone, targetIdx);

                    int rowIdx = grid.Rows.Add(
                        items.Count.ToString(), item.Title, item.Salary,
                        item.Company, item.Address, item.Phone, item.SourceUrl, item.ParsedAt);
                    if (rowIdx >= 0) grid.FirstDisplayedScrollingRowIndex = rowIdx;
                }

                if (recordHistory)
                    HistoryStore.Record(cardKey, item.Phone);

                if (items.Count % 15 == 0)
                    snapToSave = new List<VacancyItem>(items);
            }

            if (merged)
                Log(string.Format("↳ Объединено по дублю телефона (строка #{0}): +{1} | адрес: {2}", targetIdx + 1, item.Title, item.Address));

            RefreshHistoryLabel();
            if (snapToSave != null)
            {
                List<VacancyItem> copy = snapToSave;
                ThreadPool.QueueUserWorkItem(delegate { try { XlsxExporter.Save(copy, outPath); } catch { } });
            }
        }

        private void RefreshCitiesCombo()
        {
            if (cmbCities == null) return;
            string prev = cmbCities.SelectedItem != null ? cmbCities.SelectedItem.ToString() : "";
            cmbCities.Items.Clear();
            cmbCities.Items.Add("★ ВСЕ ГОРОДА ИЗ СПИСКА");
            foreach (var c in SavedCitiesStore.Cities)
                cmbCities.Items.Add(c.Name);
            if (!string.IsNullOrEmpty(prev) && cmbCities.Items.Contains(prev))
                cmbCities.SelectedItem = prev;
            else if (cmbCities.Items.Count > 1)
                cmbCities.SelectedIndex = 1;
        }

        private void OnCitySelectedChanged(object sender, EventArgs e)
        {
            if (cmbCities.SelectedIndex <= 0)
            {
                txtCityName.Text = "";
                txtStartUrl.Text = "(будут пройдены все города из списка)";
                return;
            }
            string sel = cmbCities.SelectedItem.ToString();
            var city = SavedCitiesStore.Cities.Find(c => c.Name.Equals(sel, StringComparison.OrdinalIgnoreCase));
            if (city != null)
            {
                txtCityName.Text = city.Name;
                txtStartUrl.Text = city.Url;
            }
        }

        private void OnSaveCityClicked(object sender, EventArgs e)
        {
            string url = txtStartUrl.Text.Trim();
            if (!url.StartsWith("http", StringComparison.OrdinalIgnoreCase))
            {
                MessageBox.Show(this, "Вставьте корректную ссылку 2ГИС.", "Ошибка", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            string name = txtCityName.Text.Trim();
            if (string.IsNullOrEmpty(name))
                name = SavedCitiesStore.GuessCityName(url);
            SavedCitiesStore.AddOrUpdate(name, url);
            RefreshCitiesCombo();
            cmbCities.SelectedItem = name;
            Log("Сохранена ссылка города: " + name + " -> " + url);
        }

        private void OnDeleteCityClicked(object sender, EventArgs e)
        {
            if (cmbCities.SelectedIndex <= 0) return;
            string sel = cmbCities.SelectedItem.ToString();
            if (MessageBox.Show(this, "Удалить город «" + sel + "» из списка?", "Удаление",
                MessageBoxButtons.YesNo, MessageBoxIcon.Question) == DialogResult.Yes)
            {
                SavedCitiesStore.Remove(sel);
                RefreshCitiesCombo();
                Log("Удалён город из списка: " + sel);
            }
        }

        private void CommitHhItem(VacancyItem item, string cardKey)
        {
            if (this.InvokeRequired)
            {
                this.Invoke(new Action<VacancyItem, string>(CommitHhItem), item, cardKey);
                return;
            }
            lock (dataLock)
            {
                hhItems.Add(item);
                int rowIdx = hhGrid.Rows.Add(
                    hhItems.Count.ToString(), item.Title, item.Salary,
                    item.Company, item.Address, item.ContactPerson, item.Phone, item.Email, item.SourceUrl, item.ParsedAt);
                if (rowIdx >= 0) hhGrid.FirstDisplayedScrollingRowIndex = rowIdx;
            }
            if (resultsTabs != null && resultsTabs.TabPages.Count > 1)
                resultsTabs.TabPages[1].Text = string.Format("HH.ru ({0})", hhItems.Count);
        }

        private void StartRun()
        {
            if (visibleProc != null && !visibleProc.HasExited)
            {
                try { visibleProc.Kill(); visibleProc.WaitForExit(1500); } catch { }
            }

            stopRequested = false;
            lock (dataLock)
            {
                items.Clear();
                phoneRowIndex.Clear();
                hhItems.Clear();
            }
            grid.Rows.Clear();
            hhGrid.Rows.Clear();
            if (resultsTabs != null && resultsTabs.TabPages.Count > 1)
                resultsTabs.TabPages[1].Text = "HH.ru (0)";
            btnStart.Enabled = false;
            btnTest10.Enabled = false;
            btnStop.Enabled = true;

            List<SavedCity> targets = new List<SavedCity>();
            if (cmbCities.SelectedIndex == 0)
            {
                targets.AddRange(SavedCitiesStore.Cities);
            }
            else
            {
                string curUrl = txtStartUrl.Text.Trim();
                string curName = txtCityName.Text.Trim();
                if (string.IsNullOrEmpty(curName)) curName = SavedCitiesStore.GuessCityName(curUrl);
                if (curUrl.StartsWith("http", StringComparison.OrdinalIgnoreCase))
                {
                    SavedCitiesStore.AddOrUpdate(curName, curUrl);
                    RefreshCitiesCombo();
                    targets.Add(new SavedCity { Name = curName, Url = curUrl });
                }
            }
            if (targets.Count == 0)
            {
                MessageBox.Show(this, "Нет ссылок для парсинга.", "Ошибка", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            RunOptions opts = new RunOptions
            {
                StartUrl = targets[0].Url,
                TargetCities = targets,
                KeywordFilter = txtKeyword.Text.Trim(),
                MaxScrolls = (int)numScrolls.Value,
                ClickCallButton = chkClickCall.Checked,
                OnlyWithPhone = chkOnlyWithPhone.Checked,
                CollectHhRu = chkCollectHh.Checked,
                UseHistoryDedup = chkHistoryDedup.Checked,
                ShowBrowser = chkShowBrowser.Checked,
                ProxyServer = txtProxy.Text.Trim(),
                OutputPath = txtOutput.Text.Trim(),
                MaxItemsLimit = maxItemsLimit
            };

            startedAt = DateTime.Now;
            uiTimer.Start();

            Thread worker = new Thread(delegate()
            {
                using (BrowserEngine eng = new BrowserEngine())
                {
                    try
                    {
                        if (!eng.Start(opts.ProxyServer, opts.ShowBrowser, Log))
                        {
                            this.Invoke((Action)(() => MessageBox.Show(this, "Не удалось запустить браузер.", "Ошибка", MessageBoxButtons.OK, MessageBoxIcon.Error)));
                            return;
                        }

                        for (int ci = 0; ci < opts.TargetCities.Count; ci++)
                        {
                            if (stopRequested) break;
                            var city = opts.TargetCities[ci];
                            Log(string.Format("=== Город {0}/{1}: {2} ===", ci + 1, opts.TargetCities.Count, city.Name));
                            TwoGisListScraper.Run(
                                eng.PrimaryTab,
                                opts,
                                city.Url,
                                city.Name,
                                delegate(VacancyItem item, string key) { CommitItem(item, key, opts.OutputPath, opts.UseHistoryDedup); },
                                delegate(VacancyItem hhItem, string key)
                                {
                                    bool isDirectHh = !string.IsNullOrWhiteSpace(hhItem.SourceUrl) &&
                                        (hhItem.SourceUrl.IndexOf("hh.ru", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                         hhItem.SourceUrl.IndexOf("hh.", StringComparison.OrdinalIgnoreCase) >= 0);

                                    if (!isDirectHh && hhItem.IsHhCandidate && hhItem.CardIndex >= 0 && eng.PrimaryTab != null)
                                    {
                                        string resolved = HhContactScraper.ResolveHhUrlFromTwoGisCard(
                                            eng.PrimaryTab, hhItem.FrameContextId, hhItem.CardIndex, Log);
                                        if (!string.IsNullOrWhiteSpace(resolved))
                                        {
                                            hhItem.SourceUrl = resolved;
                                            isDirectHh = resolved.IndexOf("hh.ru", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                                         resolved.IndexOf("hh.", StringComparison.OrdinalIgnoreCase) >= 0;
                                            Log("↳ Найдена ссылка HH.ru: " + resolved);
                                        }
                                    }

                                    if (isDirectHh)
                                    {
                                        HhContactScraper.Enrich(eng, hhItem, opts.ShowBrowser, Log);
                                        if (string.IsNullOrWhiteSpace(hhItem.Phone) && string.IsNullOrWhiteSpace(hhItem.Email) && string.IsNullOrWhiteSpace(hhItem.ContactPerson))
                                            Log("ℹ Контакты HH.ru скрыты (возможно, требуется вход в аккаунт HH.ru в профиле браузера).");
                                    }
                                    CommitHhItem(hhItem, key);
                                },
                                Log,
                                SetStatus,
                                delegate { return stopRequested; });
                        }

                        List<VacancyItem> finalSnap;
                        List<VacancyItem> finalHhSnap;
                        lock (dataLock)
                        {
                            finalSnap = new List<VacancyItem>(items);
                            finalHhSnap = new List<VacancyItem>(hhItems);
                        }
                        if (finalSnap.Count > 0)
                        {
                            XlsxExporter.Save(finalSnap, opts.OutputPath, "2ГИС Вакансии");
                            Log("Отчёт 2ГИС сохранён: " + opts.OutputPath + " (строк: " + finalSnap.Count + ")");
                        }
                        if (finalHhSnap.Count > 0)
                        {
                            string hhPath = Path.Combine(
                                Path.GetDirectoryName(opts.OutputPath),
                                Path.GetFileNameWithoutExtension(opts.OutputPath) + "_hh.xlsx");
                            XlsxExporter.Save(finalHhSnap, hhPath, "HH.ru");
                            Log("Отчёт HH.ru сохранён: " + hhPath + " (строк: " + finalHhSnap.Count + ")");
                        }
                        else
                        {
                            Log("Сбор завершён, записей не добавлено.");
                        }
                    }
                    catch (Exception ex)
                    {
                        Log("Ошибка выполнения: " + ex.Message);
                    }
                    finally
                    {
                        int finalCount;
                        lock (dataLock) { finalCount = items.Count; }
                        this.Invoke((Action)(() =>
                        {
                            uiTimer.Stop();
                            btnStart.Enabled = true;
                            btnTest10.Enabled = true;
                            btnStop.Enabled = false;
                            SetStatus("Готово. Компаний/строк: " + finalCount);
                        }));
                    }
                }
            });
            worker.IsBackground = true;
            worker.Start();
        }
    }

    public static class Program
    {
        [STAThread]
        public static void Main()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new MainForm());
        }
    }
}

'@

try {
    Add-Type -TypeDefinition $code -ReferencedAssemblies @(
        'System.dll',
        'System.Core.dll',
        'System.Drawing.dll',
        'System.Windows.Forms.dll',
        'System.IO.Compression.dll'
    ) -ErrorAction Stop
    [TwoGisVacancyParser.Program]::Main()
} catch {
    [System.Windows.Forms.MessageBox]::Show($_.Exception.ToString(), 'Ошибка запуска 2ГИС Парсера', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
}
