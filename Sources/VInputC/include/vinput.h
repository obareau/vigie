#pragma once
#include <AudioToolbox/AudioToolbox.h>
#include <stdint.h>

/// Contexte d'entrée : tout ce que touche le fil audio temps réel.
/// Le rappel AUHAL rend les N canaux, met à jour les crêtes et pousse
/// l'audio dans un tampon circulaire (un écrivain, un lecteur, sans verrou).
typedef struct VInput VInput;

VInput *vinput_create(AudioUnit unit, uint32_t channels, uint32_t maxFrames, uint32_t ringFrames);
void vinput_destroy(VInput *in);
/// Installe le rappel d'entrée sur l'AUHAL.
OSStatus vinput_install(VInput *in);

/// Côté lecteur (fil d'écriture disque).
uint32_t vinput_available(VInput *in);
uint32_t vinput_read(VInput *in, float *const *out, uint32_t maxFrames);

/// Crêtes linéaires depuis le dernier appel (remises à zéro).
void vinput_take_peaks(VInput *in, float *out, uint32_t n);
uint64_t vinput_dropped(VInput *in);
uint64_t vinput_rendered(VInput *in);
int32_t vinput_last_error(VInput *in);
