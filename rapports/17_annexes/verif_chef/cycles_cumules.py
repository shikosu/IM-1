# Tableau 3.1 du rapport 17 : modele de cycles d'un triangle rectangle de jambe L, avec test et ecriture Z, sans balayage.
# une ligne : parcours = 3 + vides + n ; rafales = 3 x mots + surcout (28 aujourd'hui, 18 avec M-1, 5 avec M-1 + M-2)
def tri(L, droite, serpentin, surcout, double_tampon, setup=79):
    t = libre = setup
    for r in range(L):
        n = r + 1 if droite else L - r
        vides = L - n if (droite and not serpentin) else 0
        parcours, rafales = 3 + vides + n, 3 * (n / 2 + 0.75) + surcout
        if double_tampon:
            t = max(t + parcours, libre); libre = t + rafales
        else:
            t += parcours + rafales
    return round(max(t, libre))
print("jambe droite | actuel  +M-1  +V-3  +V-1  +M-2")
for L in (14, 45):
    for d in (0, 1):
        print(L, d, "|", tri(L,d,0,28,0), tri(L,d,0,18,0), tri(L,d,0,18,1), tri(L,d,1,18,1), tri(L,d,1,5,1))
