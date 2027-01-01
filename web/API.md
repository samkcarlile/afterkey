Same-origin /api endpoints
- GET /models = map {kasper:{defaults,description,checkpoints},transkun:...}
- GET /clips = array newest first of Clip {id:string,name:string,duration:number,kind:"real"|"synthetic",start:number}
- POST /clips multipart 'file' => Clip
- GET /clips/{id} = Clip plus {results:Result[] newest first, annotations:Annotation[]}
- Result {id:string,model:"kasper"|"transkun",notes:Note[],config:object,seconds:number,peak_worker_rss_mb:number,version:string}
- Note {pitch:number,start:number,end:number,velocity:number}, seconds relative to clip
- PUT /clips/{id}/annotations JSON array of Annotation {pitch:number,start:number,end:number,kind:"missing"|"incorrect",text:string,model:string} => same
- POST /clips/{id}/run JSON {configs:{kasper:{},transkun:{}}} omit unwanted models => {job:string}
- GET /jobs/{job} => {status:"running"|"done"|"error",message:string}
- GET /clips/{id}/audio/{original or result.id} WAV
- GET /clips/{id}/midi/{result.id}?start=0&end=5 both optional
Errors use non-200 with {detail:string}
