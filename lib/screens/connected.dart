import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

final db = Supabase.instance.client;
class ConnectedGate extends StatelessWidget {
  const ConnectedGate({super.key});
  @override Widget build(BuildContext context) => StreamBuilder<AuthState>(
    stream: db.auth.onAuthStateChange, builder: (context, snapshot) {
      final user = db.auth.currentUser;
      return user == null ? const Login() : ConnectedHome(key: ValueKey(user.id), uid: user.id);
    });
}
class Login extends StatefulWidget {
  const Login({super.key});
  @override State<Login> createState()=>_LoginState();
}
class _LoginState extends State<Login> {
  final email=TextEditingController(), password=TextEditingController();
  bool busy=false; String status='';
  @override void dispose(){email.dispose();password.dispose();super.dispose();}
  Future<void> submit(bool signup) async {
    setState(()=>busy=true);
    try {
      if(signup){final result=await db.auth.signUp(email:email.text.trim(),password:password.text); if(mounted && result.session==null) setState(()=>status='Check email to confirm, then sign in. / Konfirmasi email lalu masuk.');}
      else {await db.auth.signInWithPassword(email:email.text.trim(),password:password.text);}
    } on AuthException catch(e){if(mounted)setState(()=>status=e.message);} catch(_){if(mounted)setState(()=>status='Connection failed / Koneksi gagal');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('PetAround • Connected Alpha')),body:ListView(padding:const EdgeInsets.all(24),children:[const Icon(Icons.pets,size:64,color:Color(0xff123f35)),TextField(controller:email,keyboardType:TextInputType.emailAddress,decoration:const InputDecoration(labelText:'Email')),TextField(controller:password,obscureText:true,decoration:const InputDecoration(labelText:'Password')),FilledButton(onPressed:busy?null:()=>submit(false),child:const Text('Masuk / Sign in')),OutlinedButton(onPressed:busy?null:()=>submit(true),child:const Text('Daftar / Register')),Text(status)]));
}
class ConnectedHome extends StatefulWidget {
  final String uid;
  const ConnectedHome({super.key,required this.uid});
  @override State<ConnectedHome> createState()=>_ConnectedHomeState();
}
class _ConnectedHomeState extends State<ConnectedHome> {
  final name=TextEditingController(), pet=TextEditingController(), breed=TextEditingController();
  String species='Dog', status='', visibility='invisible'; bool busy=false;
  Position? position; List<Map<String,dynamic>> nearby=[], own=[];
  GoogleMapController? map; double radius=5;
  static const mapsEnabled=bool.fromEnvironment('MAPS_ENABLED');
  @override void initState(){super.initState();run(load);}
  @override void dispose(){name.dispose();pet.dispose();breed.dispose();map?.dispose();super.dispose();}
  Future<void> run(Future<void> Function() action) async {
    if(busy)return; setState(()=>busy=true);
    try {await action();} catch(e){if(mounted)setState(()=>status=e is PostgrestException?e.message:'Operation failed / Operasi gagal: ${e.runtimeType}');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> load() async {
    final p=await db.from('profiles').select().eq('id',widget.uid).maybeSingle();
    final v=await db.from('location_preferences').select().eq('owner_id',widget.uid).maybeSingle();
    final rows=await db.from('pets').select().eq('owner_id',widget.uid);
    if(!mounted)return;setState((){name.text=p?['display_name'] as String? ?? '';visibility=v?['visibility'] as String? ?? 'invisible';own=List<Map<String,dynamic>>.from(rows);});
  }
  Future<void> locate() async {
    if(!await Geolocator.isLocationServiceEnabled()){setState(()=>status='Enable location services / Aktifkan GPS');return;}
    var perm=await Geolocator.checkPermission();if(perm==LocationPermission.denied)perm=await Geolocator.requestPermission();
    if(perm==LocationPermission.denied || perm==LocationPermission.deniedForever){if(mounted)setState(()=>status='Location denied; check device settings / Izin lokasi ditolak');return;}
    final p=await Geolocator.getCurrentPosition(locationSettings:const LocationSettings(accuracy:LocationAccuracy.high,timeLimit:Duration(seconds:20)));
    if(!mounted)return;setState(()=>position=p);await map?.animateCamera(CameraUpdate.newLatLng(LatLng(p.latitude,p.longitude)));
    await search();
  }
  Future<void> search() async {
    final p=position;if(p==null)return;
    final rows=await db.rpc('nearby_pets',params:{'lat':p.latitude,'lng':p.longitude,'radius_km':radius});
    if(mounted)setState((){nearby=List<Map<String,dynamic>>.from(rows as List);status='${nearby.length} pets / peliharaan';});
  }
  Future<void> publish() async {
    final p=position;if(p==null || name.text.trim().isEmpty)return;
    await db.rpc('publish_discovery',params:{'lat':p.latitude,'lng':p.longitude});
    if(mounted)setState((){visibility='approximate';status='Approximate area shared for 24 hours / Area perkiraan dibagikan 24 jam';});
  }
  Future<void> hide() async {await db.rpc('hide_discovery');if(mounted)setState((){visibility='invisible';status='Location hidden / Lokasi disembunyikan';});}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('PetAround • Connected'),actions:[IconButton(onPressed:busy?null:()=>run(()=>db.auth.signOut()),icon:const Icon(Icons.logout))]),body:ListView(padding:const EdgeInsets.all(16),children:[
    const Text('Connected alpha • actual account and database; social, live sharing and commerce not enabled.'),if(busy)const LinearProgressIndicator(),Text(status),
    TextField(controller:name,decoration:const InputDecoration(labelText:'Nama pemilik / Owner name')),
    FilledButton(onPressed:busy?null:()=>run(()async{await db.from('profiles').upsert({'id':widget.uid,'display_name':name.text.trim()});await load();}),child:const Text('Simpan profil / Save profile')),
    TextField(controller:pet,decoration:const InputDecoration(labelText:'Nama pet / Pet name')),TextField(controller:breed,decoration:const InputDecoration(labelText:'Ras / Breed')),
    DropdownButton<String>(value:species,items:['Dog','Cat','Bird','Rabbit','Fish','Reptile','Other'].map((s)=>DropdownMenuItem(value:s,child:Text(s))).toList(),onChanged:busy?null:(s)=>setState(()=>species=s!)),
    OutlinedButton(onPressed:busy?null:()=>run(()async{if(pet.text.trim().isEmpty)return;await db.from('pets').insert({'owner_id':widget.uid,'name':pet.text.trim(),'species':species,'breed':breed.text.trim()});pet.clear();breed.clear();await load();}),child:const Text('Tambah pet / Add pet')),
    ...own.map((p)=>ListTile(title:Text('${p['name']}'),subtitle:Text('${p['species']}'),trailing:IconButton(onPressed:busy?null:()=>run(()async{await db.from('pets').delete().eq('id',p['id']);await load();}),icon:const Icon(Icons.delete_outline)))),
    const Divider(),const Text('Explore / Jelajahi'),
    if(mapsEnabled) SizedBox(height:320,child:GoogleMap(initialCameraPosition:const CameraPosition(target:LatLng(-6.2,106.816),zoom:12),onMapCreated:(c)=>map=c,myLocationEnabled:position!=null,myLocationButtonEnabled:false,markers:nearby.map((p)=>Marker(markerId:MarkerId('${p['pet_id']}'),position:LatLng((p['latitude'] as num).toDouble(),(p['longitude'] as num).toDouble()),infoWindow:InfoWindow(title:'${p['pet_name']}',snippet:'${p['owner_name']} • approximate'))).toSet())) else const Text('Google Maps disabled; list discovery remains available.'),
    OutlinedButton(onPressed:busy?null:()=>run(locate),child:const Text('Gunakan GPS & cari / Use GPS & search')),
    Text('Radius ${radius.round()} km'),Slider(min:1,max:50,value:radius,onChanged:busy?null:(v)=>setState(()=>radius=v)),OutlinedButton(onPressed:busy||position==null?null:()=>run(search),child:const Text('Cari ulang / Refresh discovery')),
    Text('Visibility: $visibility'),const Text('Publishing shares only a coarse grid center for 24 hours. Search alone does not publish your location.'),
    FilledButton(onPressed:busy||position==null?null:()=>run(()async{final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Share approximate location? / Bagikan area perkiraan?'),content:const Text('Other signed-in users can see your area and pet profile for 24 hours.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Share'))]));if(yes==true && mounted)await publish();}),child:const Text('Bagikan area / Share area')),
    OutlinedButton(onPressed:busy?null:()=>run(hide),child:const Text('Sembunyikan / Hide')),
    ...nearby.map((p)=>ListTile(leading:const Icon(Icons.pets),title:Text('${p['pet_name']} • ${p['species']}'),subtitle:Text('${p['owner_name']} • ${p['breed']??''}'),trailing:IconButton(tooltip:'Block owner',onPressed:busy?null:()=>run(()async{await db.from('blocks').upsert({'blocker':widget.uid,'blocked':p['owner_id']});await search();}),icon:const Icon(Icons.block)))),
  ]));
}
