#include <windows.h>
#include <stdio.h>
int main(void) {
 wchar_t buf[8]={0}, name[LOCALE_NAME_MAX_LENGTH]={0}; GetUserDefaultLocaleName(name, LOCALE_NAME_MAX_LENGTH);
 SetLastError(0); int n=GetLocaleInfoEx(LOCALE_NAME_USER_DEFAULT,LOCALE_IFIRSTDAYOFWEEK,buf,2); DWORD en=GetLastError(); size_t i0=buf[0]; buf[0]=0;
 SetLastError(0); int m=GetLocaleInfoEx(name,LOCALE_IFIRSTDAYOFWEEK,buf,2); DWORD em=GetLastError(); size_t i1=buf[0]; buf[0]=0;
 SetLastError(0); int o=GetLocaleInfoEx(NULL,LOCALE_IFIRSTDAYOFWEEK,buf,8); DWORD eo=GetLastError();
 FILE* f=fopen("C:\\Users\\Public\\k196-279-nls.txt","w"); if(!f)return 2;
 fprintf(f,"x64 sizeof(void*)=%zu locale=%ls NULL len2: n=%d err=%lu first=%lc; named len2: n=%d err=%lu first=%lc; NULL len8: n=%d err=%lu first=%lc\n",sizeof(void*),name,n,en,(wchar_t)i0,m,em,(wchar_t)i1,o,eo,buf[0]); fclose(f);return 0;
}
