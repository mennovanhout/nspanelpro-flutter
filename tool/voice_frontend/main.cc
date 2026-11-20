#include <cstdio>
#include <cstdlib>
#include <algorithm>
#include <vector>
#include "voice_frontend.h"
int main(int argc,char**argv){FILE*f=fopen(argv[1],"rb");std::vector<int16_t> s;int16_t x;while(fread(&x,2,1,f)==1)s.push_back(x);
auto*fe=voice::FrontendCreate(); if(!fe){fprintf(stderr,"init fail\n");return 1;}
std::vector<uint16_t> out(40*64); size_t pos=0; int chunk=atoi(argv[2]);
while(pos<s.size()){size_t n=std::min((size_t)chunk,s.size()-pos);int k=voice::FrontendProcess(fe,&s[pos],n,out.data(),64);pos+=n;
for(int i=0;i<k;i++){for(int j=0;j<40;j++)printf("%s%.7f",j?" ":"",out[i*40+j]*0.0390625f);printf("\n");}}
voice::FrontendDestroy(fe);}
