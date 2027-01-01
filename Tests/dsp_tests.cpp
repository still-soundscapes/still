#include "NoiseDSP.h"
#include <vector>
#include <complex>
#include <cmath>
#include <cassert>
#include <chrono>
#include <iostream>
#include <algorithm>
#include <thread>
static constexpr double pi=3.141592653589793;
using C=std::complex<double>;
void fft(std::vector<C>& a){int n=int(a.size());for(int i=1,j=0;i<n;i++){int bit=n>>1;for(;j&bit;bit>>=1)j^=bit;j^=bit;if(i<j)std::swap(a[i],a[j]);}for(int len=2;len<=n;len<<=1){C wlen=std::polar(1.,-2*pi/len);for(int i=0;i<n;i+=len){C w=1;for(int j=0;j<len/2;j++){C u=a[i+j],v=a[i+j+len/2]*w;a[i+j]=u+v;a[i+j+len/2]=u-v;w*=wlen;}}}}
NoiseParameters params(int color){NoiseParameters p{};p.volume=.5;p.color=color;p.highpass=5;p.lowpass=200000;p.playing=1;p.timerRevision=1;p.timerStartRemaining=-1;return p;}
// Configurable layers share one renderer, independent of scene names.
void sceneTests() {
 const int n=65536;
 std::vector<float> a(n),b(n);
 auto p=params(0);p.volume=1;
 for(double sr:{44100.,48000.,96000.}) {
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
  const int excitationCount = 7;
#else
  const int excitationCount = 3;
#endif
  for(int excitation=0;excitation<excitationCount;excitation++) {
   NoiseLayer layer{};
   layer.excitation=excitation;layer.exponent=1.4;layer.lowHz=20;layer.highHz=12000;
   layer.eventRate=6;layer.regularity=.8;layer.attack=.002;layer.decay=.03;
   layer.variation=.6;layer.toneHz=83;
   layer.period=7;layer.jitter=.3;layer.rise=1;layer.fall=3;layer.delay=1.2;layer.floor=.1;layer.driverSeed=99;
   auto x=noise_create(sr,42),y=noise_create(sr,42);
   assert(noise_submit_layer(x,p,layer));assert(noise_submit_layer(y,p,layer));
   double peak=0,power=0;
   for(int block=0;block<12;block++) {
    noise_render(x,a.data(),nullptr,n);
    for(int i=0;i<n;i+=256)noise_render(y,b.data()+i,nullptr,256);
    assert(a==b);
    for(float v:a){assert(std::isfinite(v));peak=std::max(peak,double(std::abs(v)));power+=v*v;}
   }
   assert(power>1e-6 && peak<(excitation>=3?.951:.7));
   // Invalid submissions must not poison the current renderer or occupy its queue.
   auto invalid=layer;invalid.exponent=NAN;assert(!noise_submit_layer(x,p,invalid));
   invalid=layer;invalid.eventRate=100000;assert(!noise_submit_layer(x,p,invalid));
   invalid=layer;invalid.lowHz=invalid.highHz;assert(!noise_submit_layer(x,p,invalid));
   invalid=layer;invalid.excitation=7;assert(!noise_submit_layer(x,p,invalid));
   invalid=layer;invalid.spectralDriftRate=-0.1;assert(!noise_submit_layer(x,p,invalid));
   invalid=layer;invalid.spectralDriftRate=6.0;assert(!noise_submit_layer(x,p,invalid));
   invalid=layer;invalid.spectralDriftOctaves=2.5;assert(!noise_submit_layer(x,p,invalid));
   invalid=layer;invalid.presentationDB=NAN;assert(!noise_submit_layer(x,p,invalid));
   invalid=layer;invalid.presentationDB=25;assert(!noise_submit_layer(x,p,invalid));
   invalid=layer;invalid.presentationDB=-61;assert(!noise_submit_layer(x,p,invalid));
   invalid=layer;invalid.loudnessMode=2;assert(!noise_submit_layer(x,p,invalid));
   invalid=layer;invalid.loudnessMode=-1;assert(!noise_submit_layer(x,p,invalid));
   if(excitation>=3){invalid=layer;invalid.eventRate=0;assert(!noise_submit_layer(x,p,invalid));}
   auto invalidP=p;invalidP.volume=INFINITY;assert(!noise_submit_layer(x,invalidP,layer));
   // Pausing and changing recipe never restart the timer.
   p.timerRevision=2;p.timerSeconds=.2;p.timerStartRemaining=-1;
   assert(noise_submit_layer(x,p,layer));noise_render(x,a.data(),nullptr,uint32_t(sr*.1));
   layer.exponent=2;assert(noise_submit_layer(x,p,layer));
   noise_render(x,a.data(),nullptr,uint32_t(sr*.11));
   assert(noise_finished(x));assert(noise_remaining(x)==0);
   noise_render(x,a.data(),nullptr,256);for(int i=0;i<256;i++)assert(a[i]==0);
   p.timerRevision=1;p.timerSeconds=0;
   noise_destroy(x);noise_destroy(y);
   std::cout<<"PASS layer rate="<<sr<<" excitation="<<excitation<<" deterministic/block-invariant peak="<<peak<<"\n";
  }
 }
 // The same variable-arrival driver binds crest and delayed foam across independent seeds.
 {
  const int rate=48000,seconds=40;std::vector<float> crest(rate*seconds),foam(rate*seconds);
  NoiseLayer layer{};layer.excitation=2;layer.toneHz=100;layer.lowHz=20;layer.highHz=12000;
  layer.period=6;layer.jitter=.3;layer.rise=.6;layer.fall=2;layer.driverSeed=17;
  auto x=noise_create(rate,1),y=noise_create(rate,99);
  assert(noise_submit_layer(x,p,layer));layer.delay=1;assert(noise_submit_layer(y,p,layer));
  noise_render(x,crest.data(),nullptr,uint32_t(crest.size()));noise_render(y,foam.data(),nullptr,uint32_t(foam.size()));
  double error=0,power=0;
  for(int i=3*rate;i<int(crest.size())-rate;i++){error+=pow(crest[i]-foam[i+rate],2);power+=crest[i]*crest[i];}
  assert(error/power<1e-8);
  std::vector<double> arrivals;bool active=false;
  for(int i=0;i<int(crest.size());i++) {
   bool now=std::abs(crest[i])>1e-10;
   if(now&&!active && (arrivals.empty()||i/double(rate)-arrivals.back()>3))arrivals.push_back(i/double(rate));
   active=now;
  }
  assert(arrivals.size()>=4);double minimum=10,maximum=0;
  for(size_t i=1;i<arrivals.size();i++){double dt=arrivals[i]-arrivals[i-1];assert(dt>=4.19&&dt<=7.81);minimum=std::min(minimum,dt);maximum=std::max(maximum,dt);}
  assert(maximum-minimum>.5);
  noise_destroy(x);noise_destroy(y);
 }
 // Reconfiguring one bound layer must not restart its shared breaker timeline.
 {
  const int rate=48000;NoiseLayer layer{};layer.excitation=2;layer.toneHz=100;layer.lowHz=20;layer.highHz=12000;
  layer.period=6;layer.jitter=.3;layer.rise=.6;layer.fall=2;layer.driverSeed=17;
  auto x=noise_create(rate,1),y=noise_create(rate,99);
  assert(noise_submit_layer(x,p,layer));assert(noise_submit_layer(y,p,layer));
  for(int i=0;i<10;i++){noise_render(x,a.data(),nullptr,rate);noise_render(y,b.data(),nullptr,rate);}
  layer.exponent=1;assert(noise_submit_layer(x,p,layer));
  double error=0,power=0;
  for(int block=0;block<15;block++) {
   noise_render(x,a.data(),nullptr,rate);noise_render(y,b.data(),nullptr,rate);
   if(block>2)for(int i=0;i<rate;i++){error+=pow(a[i]-b[i],2);power+=b[i]*b[i];}
  }
  assert(error/power<1e-7);noise_destroy(x);noise_destroy(y);
 }
 // Short events expose measurable exponential/periodic arrivals without a debug API.
 for(double regularity:{0.,1.}) {
  const int rate=48000;NoiseLayer layer{};layer.excitation=1;layer.lowHz=20;layer.highHz=12000;
  layer.eventRate=5;layer.regularity=regularity;layer.attack=.001;layer.decay=.003;
  auto d=noise_create(rate,77);assert(noise_submit_layer(d,p,layer));
  std::vector<double> starts;bool active=false;int64_t sample=0;
  for(int block=0;block<90;block++) {
   noise_render(d,a.data(),nullptr,n);
   for(float value:a){bool now=value!=0;if(now&&!active && sample>rate)starts.push_back(double(sample)/rate);active=now;sample++;}
  }
  double mean=0,variance=0;
  for(size_t i=1;i<starts.size();i++)mean+=starts[i]-starts[i-1];mean/=starts.size()-1;
  for(size_t i=1;i<starts.size();i++)variance+=pow(starts[i]-starts[i-1]-mean,2);variance/=starts.size()-1;
  assert(mean>.17&&mean<.24);
  assert(regularity==1 ? variance<1e-8 : variance>.02);
  noise_destroy(d);
 }
 std::cout<<"PASS shared variable breaker identity, delayed foam, Poisson/periodic event statistics\n";
 // Saturated event pool cannot exceed eight simultaneous unit envelopes.
 {
  NoiseLayer layer{};layer.excitation=1;layer.lowHz=20;layer.highHz=12000;
  layer.eventRate=100;layer.regularity=1;layer.attack=.1;layer.decay=2;
  auto events=noise_create(48000,5),carrier=noise_create(48000,5);
  assert(noise_submit_layer(events,p,layer));auto continuous=layer;continuous.excitation=0;
  assert(noise_submit_layer(carrier,p,continuous));double overlap=0;
  for(int block=0;block<8;block++) {
   noise_render(events,a.data(),nullptr,n);noise_render(carrier,b.data(),nullptr,n);
   for(int i=0;i<n;i++){assert(std::isfinite(a[i]) && std::abs(a[i])<=.95);assert(std::abs(a[i])<=8*std::abs(b[i])+1e-7);if(std::abs(b[i])>.001)overlap=std::max(overlap,double(std::abs(a[i]/b[i])));}
  }
  assert(overlap>3);
  for(int i=0;i<64;i++)assert(noise_submit_layer(events,p,layer));
  assert(!noise_submit_layer(events,p,layer));noise_render(events,a.data(),nullptr,256);
  assert(noise_submit_layer(events,p,layer));
  noise_destroy(events);noise_destroy(carrier);
 }
 std::cout<<"PASS bounded event saturation and layer queue overflow\n";
 // Independent FFT evidence: per-Hz PSD slope, not octave-band levels.
 for(double sr:{44100.,48000.,96000.})for(double alpha:{0.,1.,2.,3.4}) {
  NoiseLayer layer{};layer.exponent=alpha;layer.lowHz=5;layer.highHz=18000;
  auto d=noise_create(sr,123);assert(noise_submit_layer(d,p,layer));
  noise_render(d,a.data(),nullptr,n);
  std::vector<C> bins(n);std::vector<double> power(n/2);
  for(int block=0;block<12;block++) {
   noise_render(d,a.data(),nullptr,n);
   for(int i=0;i<n;i++)bins[i]=double(a[i])*(.5-.5*cos(2*pi*i/(n-1)));
   fft(bins);for(int k=1;k<n/2;k++)power[k]+=std::norm(bins[k]);
  }
  std::vector<double> levels;
  for(double f:{100.,200.,400.,800.,1600.}) {
   double sum=0;int count=0;
   for(int k=1;k<n/2;k++)if(k*sr/n>=f/sqrt(2.)&&k*sr/n<f*sqrt(2.)){sum+=power[k];count++;}
   levels.push_back(10*log10(sum/count));
  }
  double slope=(-2*levels[0]-levels[1]+levels[3]+2*levels[4])/10;
  std::cout<<"Layer alpha="<<alpha<<" rate="<<sr<<" slope="<<slope<<" dB/oct\n";
  assert(std::abs(slope+3.0103*alpha)<.6);noise_destroy(d);
 }
 // A-weighted loudnessMode=1 keeps white, pink, brown and band-limited layers matched within 1 dB.
 {
  const double sr=48000;
  std::vector<double> weightedDB;
  for(auto cfg : std::vector<std::tuple<double,double,double>>{{0,20,18000},{1,20,18000},{2,20,18000},{0,300,6000}}) {
   NoiseLayer layer{};
   layer.exponent=std::get<0>(cfg);layer.lowHz=std::get<1>(cfg);layer.highHz=std::get<2>(cfg);
   layer.loudnessMode=1;
   auto d=noise_create(sr,314);assert(noise_submit_layer(d,p,layer));
   noise_render(d,a.data(),nullptr,n); // settle startup ramp
   std::vector<C> bins(n);double measured=0;
   for(int block=0;block<12;block++) {
    noise_render(d,a.data(),nullptr,n);
    for(int i=0;i<n;i++)bins[i]=double(a[i])*(.5-.5*cos(2*pi*i/(n-1)));
    fft(bins);
    for(int k=1;k<n/2;k++) {
     double f=k*sr/n,f2=f*f;
     double w=pow(10.,.1)*12194.*12194*f2*f2/((f2+20.6*20.6)*sqrt((f2+107.7*107.7)*(f2+737.9*737.9))*(f2+12194.*12194));
     measured+=std::norm(bins[k])*w*w*2/(n*double(n)*.375)/12;
    }
   }
   double err=10*log10(measured/(.03*.03));
   weightedDB.push_back(err);
   assert(std::abs(err)<1.0);
   noise_destroy(d);
  }
  std::cout<<"PASS A-weighted layer loudnessMode=1 within 1 dB across white/pink/brown/band-limited\n";
 }
 // Changing only presentationDB must smooth live without dipping to silence or resetting state.
 {
  const double sr=48000;
  NoiseLayer layer{};layer.exponent=1;layer.lowHz=20;layer.highHz=18000;layer.presentationDB=0;
  auto d=noise_create(sr,777);assert(noise_submit_layer(d,p,layer));
  noise_render(d,a.data(),nullptr,n); // settle
  layer.presentationDB=-6;assert(noise_submit_layer(d,p,layer));
  std::vector<float> transition(size_t(sr*.3));
  noise_render(d,transition.data(),nullptr,uint32_t(transition.size()));
  // Every 10 ms window during the trim change must stay non-silent (no 120 ms dip-to-zero).
  const size_t win=size_t(sr*.01);
  for(size_t pos=0;pos+win<=transition.size();pos+=win) {
   double e=0;for(size_t i=0;i<win;i++)e+=transition[pos+i]*transition[pos+i];
   assert(sqrt(e/win)>0.005);
  }
  noise_destroy(d);
  std::cout<<"PASS live presentationDB trim smooths without silence dip\n";
 }
 // Poisson spectral drift must remain deterministic, finite, and produce time-varying spectra.
 {
  const double sr=48000;
  NoiseLayer layer{};
  layer.excitation=0;layer.exponent=1.0;layer.lowHz=150;layer.highHz=2400;
  layer.loudnessMode=1;layer.spectralDriftRate=0.8;layer.spectralDriftOctaves=0.9;
  auto x=noise_create(sr,512),y=noise_create(sr,512);
  assert(noise_submit_layer(x,p,layer));assert(noise_submit_layer(y,p,layer));
  std::vector<double> ratios;
  for(int block=0;block<16;block++) {
   noise_render(x,a.data(),nullptr,n);
   for(int i=0;i<n;i+=256)noise_render(y,b.data()+i,nullptr,256);
   assert(a==b);
   for(float v:a)assert(std::isfinite(v)&&std::abs(v)<=.95);
   if(block>=1) {
    std::vector<C> bins(n);
    for(int i=0;i<n;i++)bins[i]=double(a[i])*(.5-.5*cos(2*pi*i/(n-1)));
    fft(bins);
    double lo=0,hi=0;
    for(int k=1;k<n/2;k++){double f=k*sr/n;if(f>=150&&f<600)lo+=std::norm(bins[k]);else if(f>=1200&&f<4800)hi+=std::norm(bins[k]);}
    ratios.push_back(10*log10(hi/std::max(lo,1e-20)));
   }
  }
  double spread=*std::max_element(ratios.begin(),ratios.end())-*std::min_element(ratios.begin(),ratios.end());
  assert(spread>1.5 && "Poisson spectral drift must produce measurable spectral variation");
  noise_destroy(x);noise_destroy(y);
  std::cout<<"PASS Poisson spectral drift: deterministic/block-invariant, spectral spread="<<spread<<" dB\n";
 }
 // High-cutoff spectral drift must never pass inverted bounds to std::clamp (e.g. lowHz=12000, drift=2 oct at 44.1 kHz).
 {
  for(auto cfg : std::vector<std::tuple<double,double,double>>{{44100.,12000.,18000.},{8000.,3000.,3500.}}) {
   const double sr=std::get<0>(cfg);
   NoiseLayer layer{};
   layer.excitation=0;layer.exponent=0.5;
   layer.lowHz=std::get<1>(cfg);layer.highHz=std::get<2>(cfg);
   layer.spectralDriftRate=5.0;layer.spectralDriftOctaves=2.0;
   for(uint64_t seed=1;seed<=8;seed++) {
    auto x=noise_create(sr,seed),y=noise_create(sr,seed);
    assert(noise_submit_layer(x,p,layer));assert(noise_submit_layer(y,p,layer));
    const uint32_t m=8192;
    std::vector<float> u(m),v(m);
    for(int block=0;block<6;block++) {
     noise_render(x,u.data(),nullptr,m);
     for(uint32_t i=0;i<m;i+=256)noise_render(y,v.data()+i,nullptr,256);
     assert(u==v);
     for(float s:u)assert(std::isfinite(s)&&std::abs(s)<=.95);
    }
    noise_destroy(x);noise_destroy(y);
   }
  }
  std::cout<<"PASS high-cutoff spectral drift clamp safety (44.1 kHz lowHz=12000, 2 octaves)\n";
 }
 // Cached structural-change state must stay bit-for-bit block-invariant across mid-block crossfades.
 {
  const double sr=48000;
  NoiseLayer layerA{};layerA.excitation=0;layerA.exponent=1.0;layerA.lowHz=80;layerA.highHz=8000;layerA.presentationDB=0;
  NoiseLayer layerB=layerA;layerB.exponent=2.0;layerB.lowHz=200;layerB.presentationDB=-3;
  auto x=noise_create(sr,901),y=noise_create(sr,901);
  assert(noise_submit_layer(x,p,layerA));assert(noise_submit_layer(y,p,layerA));
  std::vector<float> u(16384),v(16384);
  noise_render(x,u.data(),nullptr,16384);
  for(uint32_t i=0;i<16384;i+=256)noise_render(y,v.data()+i,nullptr,256);
  assert(u==v);
  // Structural switch completes its 120 ms (~5760 sample) fade-out + re-init + fade-in mid-block.
  assert(noise_submit_layer(x,p,layerB));assert(noise_submit_layer(y,p,layerB));
  noise_render(x,u.data(),nullptr,16384);
  for(uint32_t i=0;i<16384;i+=256)noise_render(y,v.data()+i,nullptr,256);
  assert(u==v);
  // Presentation-only trim change right after structural switch stays block-invariant and audible.
  layerB.presentationDB=-6;
  assert(noise_submit_layer(x,p,layerB));assert(noise_submit_layer(y,p,layerB));
  noise_render(x,u.data(),nullptr,16384);
  for(uint32_t i=0;i<16384;i+=256)noise_render(y,v.data()+i,nullptr,256);
  assert(u==v);
  double energy=0;for(float s:u)energy+=s*s;
  assert(energy>1e-4);
  noise_destroy(x);noise_destroy(y);
  std::cout<<"PASS cached structural-change crossfade block-invariance\n";
 }
}
void v3SceneTests() {
 // 1. Direct coverage of all 8 v3 worlds at 44.1 / 48 / 96 kHz across slider extremes.
 for (double sr : {44100., 48000., 96000.}) {
  auto *eng = noise_scene_create(sr, 2026);
  assert(eng != nullptr);
  // Invalid submissions must be rejected without poisoning state or queue.
  StillSceneControls bad{};
  bad.sceneId = -1; assert(!noise_scene_submit(eng, bad));
  bad.sceneId = STILL_SCENE_COUNT; assert(!noise_scene_submit(eng, bad));
  bad.sceneId = 0; bad.volume = -0.1f; assert(!noise_scene_submit(eng, bad));
  bad.volume = 1.5f; assert(!noise_scene_submit(eng, bad));
  bad.volume = NAN; assert(!noise_scene_submit(eng, bad));
  bad.volume = 0.7f; bad.primary = NAN; assert(!noise_scene_submit(eng, bad));
  bad.primary = 0.5; bad.timerSeconds = -1; assert(!noise_scene_submit(eng, bad));
  bad.timerSeconds = 99999; assert(!noise_scene_submit(eng, bad));
  bad.timerSeconds = 0; bad.timerStartRemaining = NAN; assert(!noise_scene_submit(eng, bad));

  std::vector<float> buf(1024);
  uint32_t rev = 1;
  for (int32_t s = 0; s < STILL_SCENE_COUNT; ++s) {
   for (double v : {0.0, 0.5, 1.0}) {
    StillSceneControls c{};
    c.sceneId = s; c.volume = 0.7f;
    c.primary = v; c.secondary = v; c.tertiary = v;
    c.playing = 1; c.timerSeconds = 0; c.timerStartRemaining = -1; c.timerRevision = rev++;
    assert(noise_scene_submit(eng, c));
    double energy = 0.0;
    for (int blk = 0; blk < 12; ++blk) {
     for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
      noise_scene_render_channel(eng, ch, int64_t(blk * 1024), buf.data(), 1024);
      for (float x : buf) {
       assert(std::isfinite(x) && std::abs(x) <= 1.85f);
       energy += double(x) * double(x);
      }
     }
    }
    assert(energy > 1e-4);
   }
  }
  noise_scene_destroy(eng);
 }
 std::cout<<"PASS v3SceneTests all 8 worlds at 44.1/48/96 kHz and invalid submission rejection\n";

 // 2. P0 regression: callbacks > 4096 frames must advance synthesis and sleep timer by EXACTLY 1x,
 // including ring-buffer overrun sizes (32769, 65536) without drifting emitters or timer.
 for (uint32_t blockSize : {4096u, 4097u, 8192u, 16384u, 32768u, 32769u, 65536u}) {
  const double sr = 48000.0;
  auto *eng = noise_scene_create(sr, 77);
  StillSceneControls c{};
  c.sceneId = STILL_SCENE_VEIL; c.volume = 0.7f;
  c.primary = 0.5; c.secondary = 0.5; c.tertiary = 0.5;
  c.playing = 1; c.timerSeconds = 60.0; c.timerStartRemaining = -1.0; c.timerRevision = 1;
  assert(noise_scene_submit(eng, c));

  std::vector<float> buf(blockSize);
  const bool expectOverrun = blockSize > 32768u;
  const int callbacks = expectOverrun ? 4 : 10;
  for (int blk = 0; blk < callbacks; ++blk) {
   if (expectOverrun) {
    const uint32_t prefix = blockSize - 32768u;
    for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
     noise_scene_render_channel(eng, ch, 0, buf.data(), blockSize);
     for (float x : buf) assert(std::isfinite(x));
     if (ch == 0) {
      double chEnergy = 0.0;
      for (float x : buf) chEnergy += double(x) * double(x);
      assert(chEnergy > 1e-5);
     } else {
      for (uint32_t i = 0; i < prefix; ++i) {
       assert(buf[i] == 0.0f && "Overrun prefix must be zero-filled");
      }
      double suffixEnergy = 0.0;
      for (uint32_t i = prefix; i < blockSize; ++i) suffixEnergy += double(buf[i]) * double(buf[i]);
      assert(suffixEnergy > 1e-5);
     }
    }
   } else {
    // Deliberately pull channels in reverse order AND repeat sampleTime = 0 to prove
    // ring-buffer cursors ignore stale/invalid CoreAudio timestamps and arbitrary pull orders.
    for (int32_t ch = STILL_SCENE_EMITTERS - 1; ch >= 0; --ch) {
     noise_scene_render_channel(eng, ch, 0, buf.data(), blockSize);
     double chEnergy = 0.0;
     for (float x : buf) { assert(std::isfinite(x)); chEnergy += double(x) * double(x); }
     assert(chEnergy > 1e-5);
    }
   }
  }
  const double elapsed = double(callbacks) * double(blockSize) / sr;
  const double expectedRem = 60.0 - elapsed;
  const double actualRem = noise_scene_remaining(eng);
  assert(std::abs(actualRem - expectedRem) < 0.25 && "Large callback must advance timer exactly 1x");
  if (expectOverrun) {
   std::vector<float> follow(1024);
   for (int32_t ch = STILL_SCENE_EMITTERS - 1; ch >= 0; --ch) {
    noise_scene_render_channel(eng, ch, 0, follow.data(), 1024);
    double followEnergy = 0.0;
    for (float x : follow) { assert(std::isfinite(x)); followEnergy += double(x) * double(x); }
    assert(followEnergy > 1e-5 && "Follow-up pull after overrun must stay synchronized");
   }
  }
  assert(noise_scene_timer_revision(eng) == 1);
  assert(noise_scene_finished(eng) == 0);
  noise_scene_destroy(eng);
 }
 std::cout<<"PASS v3SceneTests large callbacks (4096..65536 incl. overrun) advance timer 1x with repeated sampleTime=0\n";

 // 2b. Concurrent render_channel contention test (TSan + missed_frames reconciliation).
 {
  const double sr = 48000.0;
  auto *eng = noise_scene_create(sr, 55);
  StillSceneControls c{};
  c.sceneId = STILL_SCENE_VEIL; c.volume = 0.7f;
  c.primary = 0.5; c.secondary = 0.5; c.tertiary = 0.5;
  c.playing = 1; c.timerSeconds = 60.0; c.timerStartRemaining = -1.0; c.timerRevision = 1;
  assert(noise_scene_submit(eng, c));

  std::thread t0([&]() {
   std::vector<float> b(1024);
   for (int i = 0; i < 200; ++i) {
    noise_scene_render_channel(eng, 0, 0, b.data(), 1024);
    for (float x : b) assert(std::isfinite(x));
   }
  });
  std::thread t1([&]() {
   std::vector<float> b(1024);
   for (int i = 0; i < 200; ++i) {
    noise_scene_render_channel(eng, 1, 0, b.data(), 1024);
    for (float x : b) assert(std::isfinite(x));
   }
  });
  t0.join();
  t1.join();

  std::vector<float> buf(1024);
  for (int blk = 0; blk < 4; ++blk) {
   for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
    noise_scene_render_channel(eng, ch, 0, buf.data(), 1024);
    double energy = 0.0;
    for (float x : buf) { assert(std::isfinite(x)); energy += double(x) * double(x); }
    // Channels 2..11 were idle during the contention loop; blk 0 resyncs their cursor,
    // and blk >= 1 must produce live synchronized audio on every channel.
    if (blk >= 1 || ch < 2) {
     assert(energy > 1e-5);
    }
   }
  }
  const double rem = noise_scene_remaining(eng);
  assert(rem > 50.0 && rem <= 60.0);
  noise_scene_destroy(eng);
 }
 std::cout<<"PASS v3SceneTests concurrent render_channel contention and reconciliation\n";

 // 3. Direct A->B->A reversal continuity, A->B->C deferred transition, and paused scene snap.
 {
  const double sr = 48000.0;
  auto *eng = noise_scene_create(sr, 33);
  std::vector<float> buf(1024), ch0(1024);
  StillSceneControls c{};
  c.volume = 0.7f; c.primary = 0.5; c.secondary = 0.5; c.tertiary = 0.5;
  c.playing = 1; c.timerSeconds = 0; c.timerStartRemaining = -1; c.timerRevision = 1;
  auto renderAll = [&](int blocks) {
   for (int b = 0; b < blocks; ++b) {
    for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
     float *dst = (ch == 0) ? ch0.data() : buf.data();
     noise_scene_render_channel(eng, ch, 0, dst, 1024);
     double e = 0.0;
     for (uint32_t i = 0; i < 1024; ++i) {
      assert(std::isfinite(dst[i]) && std::abs(dst[i]) <= 1.85f);
      e += double(dst[i]) * double(dst[i]);
     }
     if (ch == 0 && b >= 0) assert(e > 1e-5);
    }
   }
  };
  // Direct Veil -> Cabin -> Veil reversal within first 180 ms.
  c.sceneId = STILL_SCENE_VEIL; assert(noise_scene_submit(eng, c)); renderAll(8);
  c.sceneId = STILL_SCENE_CABIN; assert(noise_scene_submit(eng, c)); renderAll(2);
  const float lastBeforeRev = ch0.back();
  c.sceneId = STILL_SCENE_VEIL; assert(noise_scene_submit(eng, c)); renderAll(1);
  const float firstAfterRev = ch0.front();
  assert(std::abs(firstAfterRev - lastBeforeRev) <= 0.35f && "A->B->A reversal must stay continuous");
  renderAll(12);
  assert(noise_scene_active_id(eng) == STILL_SCENE_VEIL && "A->B->A reversal must settle back on Veil");

  // Deferred Veil -> Cabin -> Rain transition.
  c.sceneId = STILL_SCENE_CABIN; assert(noise_scene_submit(eng, c)); renderAll(2);
  c.sceneId = STILL_SCENE_RAIN; assert(noise_scene_submit(eng, c)); renderAll(1);
  assert(noise_scene_active_id(eng) == STILL_SCENE_CABIN && "Rain must defer until active Cabin crossfade completes");
  renderAll(24);
  assert(noise_scene_active_id(eng) == STILL_SCENE_RAIN && "Deferred transition must arrive on Rain");
  noise_scene_destroy(eng);

  // Exact ring-boundary lag (32,768 frames behind, then +1,024 -> behind == rem == 1,024).
  auto *bnd = noise_scene_create(sr, 88);
  c.sceneId = STILL_SCENE_VEIL; c.playing = 1; assert(noise_scene_submit(bnd, c));
  for (int b = 0; b < 32; ++b) noise_scene_render_channel(bnd, 0, 0, buf.data(), 1024);
  noise_scene_render_channel(bnd, 0, 0, buf.data(), 1024); // write_pos = 33792; ch 1 behind = 1024 == rem
  noise_scene_render_channel(bnd, 1, 0, buf.data(), 1024); // must zero-fill AND snap ch 1 to write_pos
  for (float x : buf) assert(x == 0.0f && "Overwritten boundary callback must emit zeros");
  noise_scene_render_channel(bnd, 0, 0, ch0.data(), 1024);
  noise_scene_render_channel(bnd, 1, 0, buf.data(), 1024);
  double bndEnergy = 0.0;
  for (float x : buf) { assert(std::isfinite(x)); bndEnergy += double(x) * double(x); }
  assert(bndEnergy > 1e-5 && "Channel 1 must recover immediately after exact ring-boundary lag");
  noise_scene_destroy(bnd);

  // Natural 2.56 s pause silence threshold alignment.
  auto *nat = noise_scene_create(sr, 44);
  c.sceneId = STILL_SCENE_VEIL; c.playing = 1; assert(noise_scene_submit(nat, c));
  for (int b = 0; b < 40; ++b) {
   for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) noise_scene_render_channel(nat, ch, 0, buf.data(), 1024);
  }
  c.playing = 0; assert(noise_scene_submit(nat, c));
  for (int b = 0; b < 120; ++b) { // 2.56 s @ 48 kHz
   for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) noise_scene_render_channel(nat, ch, 0, buf.data(), 1024);
  }
  for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
   noise_scene_render_channel(nat, ch, 0, buf.data(), 1024);
   for (float x : buf) assert(x == 0.0f && "Natural 2.56 s pause must reach exact zero");
  }
  noise_scene_destroy(nat);

  // Immediate pause + mark_paused with lagging emitter must discard cached pre-pause audio and snap scene.
  auto *imm = noise_scene_create(sr, 66);
  c.sceneId = STILL_SCENE_VEIL; c.playing = 1; assert(noise_scene_submit(imm, c));
  for (int b = 0; b < 40; ++b) {
   for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) noise_scene_render_channel(imm, ch, 0, buf.data(), 1024);
  }
  // Advance ONLY ch 0 so ch 1 lags behind with pre-pause Veil cached in the ring buffer.
  noise_scene_render_channel(imm, 0, 0, ch0.data(), 1024);
  noise_scene_mark_paused(imm);
  c.sceneId = STILL_SCENE_TRAIN; c.playing = 1; assert(noise_scene_submit(imm, c));
  noise_scene_render_channel(imm, 1, 0, buf.data(), 1024);
  assert(std::abs(buf[0]) < 0.02f && "Lagging emitter after mark_paused must not replay pre-pause Veil");
  assert(noise_scene_active_id(imm) == STILL_SCENE_TRAIN && "mark_paused must snap directly to Train");
  double resumeEnergy = 0.0;
  for (int b = 0; b < 6; ++b) {
   for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
    float *dst = (ch == 1) ? ch0.data() : buf.data();
    noise_scene_render_channel(imm, ch, 0, dst, 1024);
   }
   for (float x : ch0) resumeEnergy += double(x) * double(x);
  }
  assert(resumeEnergy > 1e-4 && "Resume after mark_paused must ramp Train audio back up");
  noise_scene_destroy(imm);
 }
 std::cout<<"PASS v3SceneTests A->B->A reversal, A->B->C deferral, boundary lag, and paused scene snap\n";

 // 4. Bypass atomic toggle, timer expiry silence, and paused telemetry zeroing.
 {
  const double sr = 48000.0;
  auto *eng = noise_scene_create(sr, 99);
  assert(noise_scene_get_bypass(eng) == 0);
  noise_scene_set_bypass(eng, 1);
  assert(noise_scene_get_bypass(eng) == 1);
  noise_scene_set_bypass(eng, 0);
  assert(noise_scene_get_bypass(eng) == 0);

  StillSceneControls c{};
  c.sceneId = STILL_SCENE_STEAM; c.volume = 0.7f;
  c.primary = 0.5; c.secondary = 0.5; c.tertiary = 0.5;
  c.playing = 1; c.timerSeconds = 0.25; c.timerStartRemaining = -1; c.timerRevision = 7;
  assert(noise_scene_submit(eng, c));
  std::vector<float> buf(4096);
  for (int b = 0; b < 6; ++b) {
   for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
    noise_scene_render_channel(eng, ch, 0, buf.data(), 4096);
   }
  }
  assert(noise_scene_finished(eng) == 1);
  assert(noise_scene_remaining(eng) == 0.0);
  // Wait for gate fade-out to settle, then verify zero output and zero telemetry.
  for (int b = 0; b < 80; ++b) {
   for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
    noise_scene_render_channel(eng, ch, 0, buf.data(), 4096);
   }
  }
  for (float x : buf) assert(x == 0.0f);
  auto tel = noise_scene_telemetry(eng);
  assert(tel.lowEnergy == 0.0f && tel.midEnergy == 0.0f && tel.highEnergy == 0.0f && tel.transientPulse == 0.0f && tel.envelopeDepth == 0.0f);
  noise_scene_destroy(eng);
 }
 std::cout<<"PASS v3SceneTests atomic bypass, timer expiry silence, and paused telemetry zeroing\n";
}

int main(){
 v3SceneTests();
 sceneTests();
 uint64_t state[4]={1,2,3,4};uint64_t expected[]={0x2800001ULL,0x3800067ULL,0xcc00003800067ULL,0xcc201994400b2ULL,0x8012a2019ac433cdULL,0x8a69978acdee33baULL,0xc271134733154abdULL,0xac2ba09179169e97ULL};
 for(auto n:expected)assert(noise_rng_next(state)==n);
 uint64_t seeded[4];noise_seed(seeded,0);assert(seeded[0]==0xe220a8397b1dcdafULL);assert(seeded[1]==0x6e789e6aa1b965f4ULL);assert(seeded[2]==0x06c45d188009454fULL);assert(seeded[3]==0xf88bb8a8724c81ecULL);
 uint64_t seedOutputs[]={0x53175d61490b23dfULL,0x61da6f3dc380d507ULL,0x5c0fdf91ec9a7bfcULL,0x02eebf8c3bbe5e1aULL,0x7eca04ebaf4a5eeaULL,0x0543c37757f08d9aULL,0xdb7490c75ab5026eULL,0xd87343e6464bc959ULL};
 for(auto n:seedOutputs)assert(noise_rng_next(seeded)==n);
 std::cout<<"PASS PRNG fixed-state vectors and SplitMix64 seed=0 vectors\n";
 const int N=131072,averages=12;std::vector<float> l(N),r(N);std::vector<C> bins(N);std::vector<double> power(N/2);
 for(double sr:{44100.,48000.,96000.})for(int color=0;color<3;color++){
  auto d=noise_create(sr,2026);auto p=params(color);noise_submit(d,p);noise_render(d,l.data(),r.data(),N);
  std::fill(power.begin(),power.end(),0);auto begin=std::chrono::steady_clock::now();double renderTime=0;
  double sum=0,sum2=0,peak=0;
  for(int block=0;block<averages;block++){
   auto start=std::chrono::steady_clock::now();noise_render(d,l.data(),r.data(),N);renderTime+=std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count();
   for(int i=0;i<N;i++){assert(std::isfinite(l[i]));assert(std::abs(l[i])<=.95);sum+=l[i];sum2+=l[i]*l[i];peak=std::max(peak,double(std::abs(l[i])));bins[i]=double(l[i])*(.5-.5*cos(2*pi*i/(N-1)));}fft(bins);for(int k=1;k<N/2;k++)power[k]+=std::norm(bins[k]);
  }
  std::vector<double> xs,ys;
  for(double f=20;f<=5120;f*=2){double e=0;int count=0;for(int k=1;k<N/2;k++){double hz=k*sr/N;if(hz>=f/sqrt(2.)&&hz<f*sqrt(2.)){e+=power[k];count++;}}xs.push_back(log2(f));ys.push_back(10*log10(e/count));}
  double mx=0,my=0;for(int i=0;i<int(xs.size());i++){mx+=xs[i];my+=ys[i];}mx/=xs.size();my/=ys.size();double num=0,den=0,maxResidual=0;for(int i=0;i<int(xs.size());i++){num+=(xs[i]-mx)*(ys[i]-my);den+=(xs[i]-mx)*(xs[i]-mx);}double slope=num/den;for(int i=0;i<int(xs.size());i++)maxResidual=std::max(maxResidual,std::abs(ys[i]-(my+slope*(xs[i]-mx))));
  std::cout<<"rate="<<sr<<" color="<<color<<" slope="<<slope<<" dB/oct, residual="<<maxResidual<<" dB, render duty="<<100*renderTime/(N*averages/sr)<<"%, peak="<<peak<<" mean="<<sum/(N*averages)<<"\n";
  assert(std::abs(slope-(-3.0*color))<.55);assert(maxResidual<1.5);assert(std::abs(sum/(N*averages))<.01);noise_destroy(d);
 }
 // Measure rendered output independently with windowed FFT A-weighted energy.
 // Covers all textures, color blends, EQ/filter extremes, and stereo widths.
 for(int setting=0;setting<18;setting++) {
  const double sr=48000;auto d=noise_create(sr,987);
  auto p=params(1);p.volume=1;p.highpass=20;p.lowpass=18000;
  int sound=setting%9;
  if(sound<4){p.texture=0;p.color=sound*.6666667f;}else p.texture=sound-3;
  if(setting>=9){p.highpass=800;p.lowpass=1000;p.warmth=9;p.presence=-9;}
  p.width=setting%2;p.motion=setting%2;
  noise_submit(d,p);noise_render(d,l.data(),r.data(),N);
  double measured=0;
  for(int block=0;block<16;block++) {
   noise_render(d,l.data(),r.data(),N);
   for(int channel=0;channel<2;channel++) {
    const auto &samples=channel==0?l:r;
    for(int i=0;i<N;i++)bins[i]=double(samples[i])*(.5-.5*cos(2*pi*i/(N-1)));
    fft(bins);
    for(int k=1;k<N/2;k++) {
     double f=k*sr/N,f2=f*f;
     double w=pow(10.,.1)*12194.*12194*f2*f2/((f2+20.6*20.6)*sqrt((f2+107.7*107.7)*(f2+737.9*737.9))*(f2+12194.*12194));
     measured+=std::norm(bins[k])*w*w*2/(N*double(N)*.375)/32;
    }
   }
  }
  double errorDB=10*log10(measured/(.025*.025));
  std::cout<<"Loudness setting="<<setting<<" target error="<<errorDB<<" dB\n";
  assert(std::abs(errorDB)<1.0);noise_destroy(d);
 }
 std::cout<<"PASS weighted loudness within 1 dB across textures, colors, filters and stereo settings\n";
 auto a=noise_create(48000,42),b=noise_create(48000,42);auto p=params(1);noise_submit(a,p);noise_submit(b,p);noise_render(a,l.data(),r.data(),N);std::vector<float> other(N),otherR(N);noise_render(b,other.data(),otherR.data(),N);assert(l==other&&r==otherR);noise_destroy(b);
 for(int i=0;i<64;i++)assert(noise_submit(a,p)==1);assert(noise_submit(a,p)==0);noise_render(a,l.data(),r.data(),256);assert(noise_submit(a,p)==1);
 p.timerSeconds=.1;p.timerRevision=2;noise_submit(a,p);noise_render(a,l.data(),r.data(),4800);noise_render(a,l.data(),r.data(),64);assert(noise_finished(a));assert(noise_remaining(a)==0);for(int i=0;i<64;i++)assert(l[i]==0&&r[i]==0);noise_destroy(a);
 for(int texture=0;texture<6;texture++) {auto d=noise_create(48000,9);p=params(1);p.texture=texture;p.width=1;p.motion=1;p.warmth=9;p.presence=9;noise_submit(d,p);noise_render(d,l.data(),r.data(),N);for(int i=0;i<N;i++){assert(std::isfinite(l[i])&&std::isfinite(r[i]));assert(std::abs(l[i])<=.95&&std::abs(r[i])<=.95);}noise_destroy(d);}
 for(float width:{0.f,.55f,1.f}){
  auto d=noise_create(48000,123);p=params(0);p.width=width;noise_submit(d,p);noise_render(d,l.data(),r.data(),N);noise_render(d,l.data(),r.data(),N);
  double ll=0,rr=0,lr=0;for(int i=0;i<N;i++){ll+=l[i]*l[i];rr+=r[i]*r[i];lr+=l[i]*r[i];}
  double correlation=lr/sqrt(ll*rr);assert(std::abs(correlation-cos(width*pi/2))<.025);if(width==0)assert(l==r);noise_destroy(d);
 }
 // Each horizontal position must have a unique channel-gain pattern,
 // with identical total signal power and no bass-only LFE content.
 std::vector<std::vector<double>> patterns;
 for(int direction=0;direction<6;direction++) {
  auto d=noise_create(48000,42);auto sp=params(0);sp.motion=0;sp.width=0;noise_submit(d,sp);
  std::vector<std::vector<float>> channels(8,std::vector<float>(N));
  noise_render_surround(d,channels[0].data(),channels[1].data(),channels[2].data(),channels[3].data(),channels[4].data(),channels[5].data(),channels[6].data(),channels[7].data(),N,direction);
  std::vector<double> power(8,0);double total=0;
  for(int c=0;c<8;c++){for(float v:channels[c])power[c]+=v*v;total+=power[c];}
  assert(total>0 && power[3]==0);
  for(auto &v:power)v/=total;
  // Side and rear checks must address their own channel without bleed.
  const int isolatedChannel[6]={4,5,2,-1,6,7};
  if(isolatedChannel[direction]>=0) {
   for(int c=0;c<8;c++) assert(std::abs(power[c]-(c==isolatedChannel[direction]?1.0:0.0))<1e-10);
  } else {
   assert(std::abs(power[6]-.5)<1e-10 && std::abs(power[7]-.5)<1e-10);
  }
  for(const auto &prior:patterns){double delta=0;for(int c=0;c<8;c++)delta+=std::abs(prior[c]-power[c]);assert(delta>.1);}
  patterns.push_back(power);noise_destroy(d);
 }
 std::cout<<"PASS six distinct horizontal surround positions and silent LFE\n";
 // Retain regression coverage for the legacy channel-bed utility, including
 // front/rear isolation. The legacy horizontal renderer is tested above.
 double referencePower=0;
 for(int direction=0;direction<8;direction++) {
  auto d=noise_create(48000,42);auto sp=params(0);sp.motion=0;sp.width=0;noise_submit(d,sp);
  std::vector<std::vector<float>> channels(10,std::vector<float>(N));
  noise_render_spatial(d,channels[0].data(),channels[1].data(),channels[2].data(),channels[3].data(),channels[4].data(),channels[5].data(),channels[6].data(),channels[7].data(),channels[8].data(),channels[9].data(),N,direction);
  std::vector<double> power(10,0);double total=0;
  for(int c=0;c<10;c++){for(float v:channels[c]){assert(std::isfinite(v));power[c]+=v*v;}total+=power[c];}
  assert(total>0 && power[3]==0);
  if(direction==0)referencePower=total;
  assert(std::abs(total/referencePower-1)<1e-6);
  const int channel[8]={0,1,2,-1,8,9,6,7};
  for(int c=0;c<10;c++) {
   double expected=channel[direction]<0 ? ((c==6||c==7)?.5:0) : (c==channel[direction]?1:0);
   assert(std::abs(power[c]/total-expected)<1e-6);
  }
  // Movement remains finite, keeps LFE silent and retains height energy.
  sp.motion=1;noise_submit(d,sp);
  noise_render_spatial(d,channels[0].data(),channels[1].data(),channels[2].data(),channels[3].data(),channels[4].data(),channels[5].data(),channels[6].data(),channels[7].data(),channels[8].data(),channels[9].data(),N,direction);
  for(int c=0;c<10;c++)for(float v:channels[c])assert(std::isfinite(v)&&std::abs(v)<=.95);
  for(float v:channels[3])assert(v==0);
  noise_destroy(d);
 }
 std::cout<<"PASS legacy bed utility: eight isolated positions, equal power, full-range top/bottom, silent LFE and stable movement\n";
 auto stable=noise_create(48000,45);
 // Diagnostic noise_submit must reject non-finite or out-of-range parameters, and null renders must not crash.
 {
  auto bad=params(1);bad.volume=NAN;assert(noise_submit(stable,bad)==0);
  bad=params(1);bad.volume=1.5f;assert(noise_submit(stable,bad)==0);
  bad=params(1);bad.color=INFINITY;assert(noise_submit(stable,bad)==0);
  bad=params(1);bad.highpass=-1;assert(noise_submit(stable,bad)==0);
  bad=params(1);bad.lowpass=NAN;assert(noise_submit(stable,bad)==0);
  bad=params(1);bad.warmth=30;assert(noise_submit(stable,bad)==0);
  bad=params(1);bad.presence=-30;assert(noise_submit(stable,bad)==0);
  bad=params(1);bad.width=2;assert(noise_submit(stable,bad)==0);
  bad=params(1);bad.motion=-0.1f;assert(noise_submit(stable,bad)==0);
  bad=params(1);bad.texture=6;assert(noise_submit(stable,bad)==0);
  bad=params(1);bad.timerSeconds=-5;assert(noise_submit(stable,bad)==0);
  bad=params(1);bad.timerStartRemaining=NAN;assert(noise_submit(stable,bad)==0);
  std::vector<float> z(16, 1.0f), zr(16, 1.0f);
  noise_render(nullptr, z.data(), zr.data(), 16);
  for(int i=0;i<16;i++)assert(z[i]==0.0f && zr[i]==0.0f);
  std::fill(zr.begin(), zr.end(), 1.0f);
  noise_render(stable, nullptr, zr.data(), 16);
  for(int i=0;i<16;i++)assert(zr[i]==0.0f);
  // Legacy surround/spatial renderers must zero non-null outputs on null dsp or null channel pointer.
  {
   std::vector<std::vector<float>> ch8(8, std::vector<float>(16, 1.0f));
   noise_render_surround(nullptr, ch8[0].data(), ch8[1].data(), ch8[2].data(), ch8[3].data(), ch8[4].data(), ch8[5].data(), ch8[6].data(), ch8[7].data(), 16, 0);
   for(int c=0;c<8;c++)for(int i=0;i<16;i++)assert(ch8[c][i]==0.0f);
   for(int c=0;c<8;c++)std::fill(ch8[c].begin(), ch8[c].end(), 1.0f);
   noise_render_surround(stable, ch8[0].data(), ch8[1].data(), nullptr, ch8[3].data(), ch8[4].data(), ch8[5].data(), ch8[6].data(), ch8[7].data(), 16, 0);
   for(int c=0;c<8;c++)if(c!=2)for(int i=0;i<16;i++)assert(ch8[c][i]==0.0f);
   std::vector<std::vector<float>> ch10(10, std::vector<float>(16, 1.0f));
   noise_render_spatial(nullptr, ch10[0].data(), ch10[1].data(), ch10[2].data(), ch10[3].data(), ch10[4].data(), ch10[5].data(), ch10[6].data(), ch10[7].data(), ch10[8].data(), ch10[9].data(), 16, 0);
   for(int c=0;c<10;c++)for(int i=0;i<16;i++)assert(ch10[c][i]==0.0f);
   for(int c=0;c<10;c++)std::fill(ch10[c].begin(), ch10[c].end(), 1.0f);
   noise_render_spatial(stable, ch10[0].data(), ch10[1].data(), ch10[2].data(), ch10[3].data(), ch10[4].data(), ch10[5].data(), ch10[6].data(), ch10[7].data(), nullptr, ch10[9].data(), 16, 0);
   for(int c=0;c<10;c++)if(c!=8)for(int i=0;i<16;i++)assert(ch10[c][i]==0.0f);
  }
  assert(noise_remaining(nullptr)==-1);
  assert(noise_finished(nullptr)==0);
  assert(noise_timer_revision(nullptr)==0);
 }
 for(int block=0;block<200;block++){p=params(block%3);p.texture=block%6;p.width=(block%2);p.highpass=block%2?800:20;p.lowpass=block%2?1000:20000;p.warmth=block%2?9:-9;p.presence=-p.warmth;noise_submit(stable,p);noise_render(stable,l.data(),r.data(),2048);for(int i=0;i<2048;i++)assert(std::isfinite(l[i])&&std::abs(l[i])<=.95);}
 p.playing=0;noise_submit(stable,p);noise_render(stable,l.data(),r.data(),N);noise_render(stable,l.data(),r.data(),N);for(int i=N-128;i<N;i++)assert(std::abs(l[i])<1e-6);noise_destroy(stable);
 std::cout<<"PASS reproducibility, queue overflow, exact timer silence, texture bounds, stereo correlation, rapid control stability, pause fade\n";
}
