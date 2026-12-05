# Tarla Analiz – değişmez kurallar

Bu uygulamada çalışan herkes (Claude dahil) bu kurallara uyar:

1. **Uygulama asla öngöremez, tahmin yürütemez.** Eğim dışında hiçbir veriyi kendince yorumlayamaz.
2. **Çevrede ev ya da yapı görünmesi imar olduğu anlamına gelmez.** Evler kaçak yapı olabilir.
   "Köy içi", "köy civarı", "imarlı" gibi hükümler resmi kaynakla teyit edilmeden yazılmaz.
3. **Sorgulanmamış, teyit edilmemiş hiçbir bilgi gösterilmez.** Bir bilgi çekilemediyse ya da bulunamadıysa
   o satır uygulamada da afişte de hiç gösterilmez (boş, "bilgi yok", "bulunamadı", "alınamadı" satırı olmaz).
   Tek istisna: Tapu Kadastro sorgu limiti dolduğunda verilerin eksik olduğunu söyleyen uyarı.
4. **Veriler kaynağından geldiği gibi gösterilir** ve kaynağı belirtilir; kendi kuralımızla elenmez,
   yanlışsa kaynak sorgulanır.
5. Tapuda niteliği arsa, ev/bina/kargir/ahşap/konut, depo, ahır, ağıl olan parseller kullanıcının kararıyla
   "İmar izinli yerler" listesinde gösterilir (kaynak: tapu kaydı, mesafe ve ada/parsel ile).
   Bu liste, sorgulanan parselin kendisi için imar / köy içi hükmü vermez.
6. Alan büyüklüğü ya da kadastro yolu cephesinden imar / yapı izni sonucu çıkarılmaz (bağ evi satırı yoktur).
   Parselin niteliği her yerde tapuda ne yazıyorsa o yazılır.
7. **Köy içi** bilgisi yalnızca Tapu Kadastro'daki **mevki = "Köyiçi"** kaydından alınır (parselin kendisi ve
   komşuları için). Mevkisi Köyiçi olan parseller "İmar izinli yerler" listesine girer. Başka hiçbir
   işaretten (çevredeki ev, arsa, mesafe) köy içi sonucu çıkarılmaz.
8. **Hiçbir bilgi kırpılmaz, küçültülmez, atlanmaz** (temel kural). Uygulamada edinilen her bilgi afişte de
   aynen görünür. Bilgi çoksa afiş aşağı doğru uzar; sığdırmak için yazı küçültülmez, satır gizlenmez.
9. **Su kaynakları** (baraj, göl, gölet, nehir, dere, çay, kanal, arık) gösterilir; adı olmayan yer yok sayılmaz,
   "adı haritada kayıtlı değil" yazılır. 10 km içindeki her baraj seddesi (adlı / adsız) gösterilir. Seddesi olmayan
   adsız su yalnızca gerçek göl boyundaysa (250 m+) gösterilir. Havuzlar (süs, yüzme, yangın, balık) ve atık su /
   arıtma havuzları su kaynağı değildir, gösterilmez. "Baraj gölü" gibi uydurma ad konmaz.
10. Kaba (yaklaşık) bir ölçümün yanılma payı mesafeden büyükse sayı yazılmaz (ör. deniz "3 km'den yakın, yaklaşık").
